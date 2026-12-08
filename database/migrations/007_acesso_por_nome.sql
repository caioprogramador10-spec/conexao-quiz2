-- =============================================================================
-- CONEXÃO QUIZ — 007_acesso_por_nome.sql
-- Participantes entram só com o nome (login anônimo do Supabase Auth).
-- O administrador continua sendo uma conta com e-mail + senha, criada no painel.
--
-- Execute DEPOIS das migrations 001 a 006. Pode ser executado mais de uma vez.
-- Requer: Authentication → Sign In / Providers → "Allow anonymous sign-ins" LIGADO.
-- =============================================================================

-- 1) Perfis de quem entra só com o nome não têm e-mail
alter table public.profiles alter column email drop not null;

-- 2) Domínio: contas anônimas são permitidas; contas com e-mail continuam
--    restritas aos domínios autorizados (ex.: a conta do administrador).
create or replace function public.enforce_corporate_domain()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Conta anônima (entrada só com o nome) sem e-mail: permitida
  if coalesce(new.is_anonymous, false) and new.email is null then
    return new;
  end if;
  if new.email is null or not public.is_email_domain_allowed(new.email) then
    raise exception 'E-mail fora do domínio corporativo autorizado.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

-- 3) Perfil automático: usa o nome informado na entrada
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_meta  text := regexp_replace(trim(coalesce(new.raw_user_meta_data ->> 'full_name', '')), '\s+', ' ', 'g');
  v_local text := split_part(coalesce(new.email, ''), '@', 1);
  v_name  text;
begin
  v_name := coalesce(
    nullif(v_meta, ''),
    nullif(initcap(regexp_replace(v_local, '[._-]+', ' ', 'g')), ''),
    'Participante'
  );
  if char_length(v_name) < 2 then v_name := 'Participante'; end if;
  insert into public.profiles (id, email, full_name, display_name, role)
  values (new.id, lower(new.email), left(v_name, 120), left(v_name, 40), 'participant')
  on conflict (id) do nothing;

  insert into public.activity_logs (user_id, action, entity_type, entity_id, metadata)
  values (new.id, 'user.signup', 'profile', new.id,
          jsonb_build_object('anonymous', coalesce(new.is_anonymous, false)));
  return new;
end;
$$;

-- 4) Nome obrigatório e com tamanho razoável (também vale para edições)
create or replace function public.validate_profile_name()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.display_name := regexp_replace(trim(coalesce(new.display_name, '')), '\s+', ' ', 'g');
  new.full_name := regexp_replace(trim(coalesce(new.full_name, '')), '\s+', ' ', 'g');
  if char_length(new.display_name) < 2 then
    raise exception 'Informe um nome com pelo menos 2 letras.' using errcode = '22023';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_profile_name on public.profiles;
create trigger validate_profile_name
  before insert or update of display_name, full_name on public.profiles
  for each row execute function public.validate_profile_name();
