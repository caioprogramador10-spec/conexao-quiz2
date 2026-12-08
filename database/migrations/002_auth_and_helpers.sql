-- =============================================================================
-- QUIZ CORPORATIVO — 002_auth_and_helpers.sql
-- Funções auxiliares de autorização, bloqueio de domínio no backend,
-- criação automática de perfil e proteção de campos sensíveis.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Utilitários
-- -----------------------------------------------------------------------------
create or replace function public.email_domain(p_email text)
returns text
language sql
immutable
set search_path = ''
as $$
  select lower(split_part(trim(coalesce(p_email, '')), '@', 2))
$$;

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- -----------------------------------------------------------------------------
-- Autorização (SECURITY DEFINER para não depender das policies de profiles
-- e evitar recursão em RLS)
-- -----------------------------------------------------------------------------
create or replace function public.current_app_role()
returns public.app_role
language sql
stable
security definer
set search_path = ''
as $$
  select p.role from public.profiles p where p.id = auth.uid() and p.active
$$;

create or replace function public.is_active_user()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.profiles p where p.id = auth.uid() and p.active)
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.current_app_role() = 'admin', false)
$$;

create or replace function public.is_presenter()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.current_app_role() in ('admin', 'presenter'), false)
$$;

-- Pode editar o quiz: admin ou apresentador autor
create or replace function public.can_edit_quiz(p_quiz_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.is_admin()
      or (public.is_presenter() and exists (
            select 1 from public.quizzes q where q.id = p_quiz_id and q.created_by = auth.uid()))
$$;

-- Pode ver os dados da sala: anfitrião, admin ou participante
create or replace function public.is_room_member(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.is_active_user() and (
       public.is_admin()
    or exists (select 1 from public.rooms r where r.id = p_room_id and r.host_id = auth.uid())
    or exists (select 1 from public.participants pa where pa.room_id = p_room_id and pa.user_id = auth.uid())
  )
$$;

-- Lança erro se o usuário não estiver autenticado/ativo
create or replace function public.assert_active_user()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Não autenticado.' using errcode = '28000';
  end if;
  if not public.is_active_user() then
    raise exception 'Usuário inativo ou sem perfil.' using errcode = '42501';
  end if;
end;
$$;

-- Registro interno de auditoria (não exposto aos clientes)
create or replace function public.log_activity(
  p_action text, p_entity_type text default null, p_entity_id uuid default null, p_metadata jsonb default '{}'::jsonb)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.activity_logs (user_id, action, entity_type, entity_id, metadata)
  values (auth.uid(), p_action, p_entity_type, p_entity_id, coalesce(p_metadata, '{}'::jsonb));
$$;

-- -----------------------------------------------------------------------------
-- Verificação de domínio (pública, usada pela tela de login apenas para UX;
-- a regra efetiva é aplicada pelo trigger em auth.users)
-- -----------------------------------------------------------------------------
create or replace function public.is_email_domain_allowed(p_email text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.allowed_email_domains d
    where d.active and lower(d.domain) = public.email_domain(p_email)
  )
$$;

-- -----------------------------------------------------------------------------
-- BACKEND: bloqueia criação/alteração de usuários fora do domínio permitido.
-- Como o trigger roda dentro do Postgres, nenhuma chamada da API de Auth
-- consegue criar conta com e-mail de outro domínio.
-- -----------------------------------------------------------------------------
create or replace function public.enforce_corporate_domain()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.email is null or not public.is_email_domain_allowed(new.email) then
    raise exception 'E-mail fora do domínio corporativo autorizado.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists enforce_corporate_domain_on_insert on auth.users;
create trigger enforce_corporate_domain_on_insert
  before insert on auth.users
  for each row execute function public.enforce_corporate_domain();

drop trigger if exists enforce_corporate_domain_on_email_change on auth.users;
create trigger enforce_corporate_domain_on_email_change
  before update of email on auth.users
  for each row when (new.email is distinct from old.email)
  execute function public.enforce_corporate_domain();

-- -----------------------------------------------------------------------------
-- Cadastro automático do perfil
-- -----------------------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_local text := split_part(new.email, '@', 1);
  v_name  text;
begin
  v_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
    initcap(regexp_replace(v_local, '[._-]+', ' ', 'g'))
  );
  insert into public.profiles (id, email, full_name, display_name, role)
  values (new.id, lower(new.email), left(v_name, 120), left(split_part(v_name, ' ', 1), 24), 'participant')
  on conflict (id) do nothing;

  insert into public.activity_logs (user_id, action, entity_type, entity_id)
  values (new.id, 'user.signup', 'profile', new.id);
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Mantém e-mail do perfil sincronizado
create or replace function public.handle_user_email_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.profiles set email = lower(new.email) where id = new.id;
  return new;
end;
$$;

drop trigger if exists on_auth_user_email_changed on auth.users;
create trigger on_auth_user_email_changed
  after update of email on auth.users
  for each row when (new.email is distinct from old.email)
  execute function public.handle_user_email_change();

-- -----------------------------------------------------------------------------
-- Proteção de campos sensíveis do perfil:
-- usuários comuns NÃO podem alterar role, active, email ou id.
-- (auth.uid() nulo = SQL Editor / service_role / triggers internos)
-- -----------------------------------------------------------------------------
create or replace function public.protect_profile_fields()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if new.role is distinct from old.role
       or new.active is distinct from old.active
       or (new.email is distinct from old.email
           and new.email is distinct from (select lower(u.email) from auth.users u where u.id = new.id))
       or new.id is distinct from old.id
       or new.created_at is distinct from old.created_at then
      raise exception 'Você não tem permissão para alterar estes campos.' using errcode = '42501';
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists protect_profile_fields on public.profiles;
create trigger protect_profile_fields
  before update on public.profiles
  for each row execute function public.protect_profile_fields();

-- -----------------------------------------------------------------------------
-- updated_at e contadores
-- -----------------------------------------------------------------------------
drop trigger if exists quizzes_updated_at on public.quizzes;
create trigger quizzes_updated_at before update on public.quizzes
  for each row execute function public.set_updated_at();

drop trigger if exists questions_updated_at on public.questions;
create trigger questions_updated_at before update on public.questions
  for each row execute function public.set_updated_at();

drop trigger if exists rooms_updated_at on public.rooms;
create trigger rooms_updated_at before update on public.rooms
  for each row execute function public.set_updated_at();

create or replace function public.refresh_question_count()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quiz uuid := coalesce(new.quiz_id, old.quiz_id);
begin
  update public.quizzes
     set question_count = (select count(*) from public.questions where quiz_id = v_quiz)
   where id = v_quiz;
  return null;
end;
$$;

drop trigger if exists questions_count_trg on public.questions;
create trigger questions_count_trg
  after insert or delete on public.questions
  for each row execute function public.refresh_question_count();

-- -----------------------------------------------------------------------------
-- Permissões de execução: funções internas não podem ser chamadas pela API
-- -----------------------------------------------------------------------------
revoke execute on function public.log_activity(text, text, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.enforce_corporate_domain() from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.handle_user_email_change() from public, anon, authenticated;
revoke execute on function public.protect_profile_fields() from public, anon, authenticated;
revoke execute on function public.refresh_question_count() from public, anon, authenticated;
revoke execute on function public.assert_active_user() from public, anon;

-- Funções de checagem usadas pelas policies (somente usuários autenticados)
revoke execute on function public.current_app_role() from public, anon;
revoke execute on function public.is_active_user() from public, anon;
revoke execute on function public.is_admin() from public, anon;
revoke execute on function public.is_presenter() from public, anon;
revoke execute on function public.can_edit_quiz(uuid) from public, anon;
revoke execute on function public.is_room_member(uuid) from public, anon;
grant execute on function public.current_app_role() to authenticated;
grant execute on function public.is_active_user() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_presenter() to authenticated;
grant execute on function public.can_edit_quiz(uuid) to authenticated;
grant execute on function public.is_room_member(uuid) to authenticated;

-- A checagem de domínio pode ser chamada antes do login (somente retorna boolean)
grant execute on function public.is_email_domain_allowed(text) to anon, authenticated;
