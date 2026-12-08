-- =============================================================================
-- QUIZ CORPORATIVO — 006_rls_storage_realtime.sql
-- Row Level Security em TODAS as tabelas expostas, privilégios mínimos,
-- buckets do Storage e publicação Realtime.
--
-- Estratégia:
--   * Leitura: policies de SELECT restritivas.
--   * Escrita: quase tudo passa por RPCs SECURITY DEFINER (validadas).
--     Os papéis anon/authenticated NÃO recebem INSERT/UPDATE/DELETE nessas
--     tabelas — mesmo que uma policy fosse criada por engano, o GRANT barra.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Habilita RLS
-- -----------------------------------------------------------------------------
alter table public.allowed_email_domains enable row level security;
alter table public.app_settings          enable row level security;
alter table public.profiles              enable row level security;
alter table public.quizzes               enable row level security;
alter table public.questions             enable row level security;
alter table public.alternatives          enable row level security;
alter table public.question_answer_keys  enable row level security;
alter table public.rooms                 enable row level security;
alter table public.participants          enable row level security;
alter table public.answers               enable row level security;
alter table public.quiz_attempts         enable row level security;
alter table public.quiz_attempt_answers  enable row level security;
alter table public.user_scores           enable row level security;
alter table public.activity_logs         enable row level security;

-- -----------------------------------------------------------------------------
-- Privilégios mínimos
-- -----------------------------------------------------------------------------
revoke all on all tables in schema public from anon;
revoke insert, update, delete, truncate, references, trigger on all tables in schema public from authenticated;
grant select on all tables in schema public to authenticated;

-- Exceções de escrita direta (protegidas por RLS + triggers)
grant update (display_name, full_name, avatar_url, last_seen_at) on public.profiles to authenticated;
grant insert, update, delete on public.allowed_email_domains to authenticated; -- somente admin via RLS
grant insert, update, delete on public.app_settings to authenticated;          -- somente admin via RLS

-- -----------------------------------------------------------------------------
-- Helper: anfitrião da sala
-- -----------------------------------------------------------------------------
create or replace function public.is_room_host(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.is_admin()
      or exists (select 1 from public.rooms r where r.id = p_room_id and r.host_id = auth.uid())
$$;
revoke execute on function public.is_room_host(uuid) from public, anon;
grant execute on function public.is_room_host(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- allowed_email_domains — somente administradores
-- -----------------------------------------------------------------------------
drop policy if exists "domains_admin_all" on public.allowed_email_domains;
create policy "domains_admin_all" on public.allowed_email_domains
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- -----------------------------------------------------------------------------
-- app_settings — leitura para usuários ativos, escrita para admin
-- -----------------------------------------------------------------------------
drop policy if exists "settings_read" on public.app_settings;
create policy "settings_read" on public.app_settings
  for select to authenticated
  using (public.is_active_user());

drop policy if exists "settings_admin_insert" on public.app_settings;
create policy "settings_admin_insert" on public.app_settings
  for insert to authenticated with check (public.is_admin());
drop policy if exists "settings_admin_update" on public.app_settings;
create policy "settings_admin_update" on public.app_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "settings_admin_delete" on public.app_settings;
create policy "settings_admin_delete" on public.app_settings
  for delete to authenticated using (public.is_admin());

-- -----------------------------------------------------------------------------
-- profiles — cada um vê o próprio; admin vê todos.
-- Nomes de outros usuários aparecem apenas via RPCs de ranking.
-- UPDATE: só colunas liberadas pelo GRANT; role/active protegidos por trigger.
-- -----------------------------------------------------------------------------
drop policy if exists "profiles_select_self_or_admin" on public.profiles;
create policy "profiles_select_self_or_admin" on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_admin());

drop policy if exists "profiles_update_self" on public.profiles;
create policy "profiles_update_self" on public.profiles
  for update to authenticated
  using (id = auth.uid() and active)
  with check (id = auth.uid());

-- -----------------------------------------------------------------------------
-- quizzes — publicados para todos os ativos; rascunhos/arquivados só autor/admin
-- -----------------------------------------------------------------------------
drop policy if exists "quizzes_select" on public.quizzes;
create policy "quizzes_select" on public.quizzes
  for select to authenticated
  using (public.is_active_user()
         and (status = 'published' or created_by = auth.uid() or public.is_admin()));

-- -----------------------------------------------------------------------------
-- questions / alternatives / question_answer_keys — somente editores.
-- Participantes recebem perguntas apenas pelas RPCs de jogo, uma por vez,
-- e nunca recebem o gabarito antes da hora.
-- -----------------------------------------------------------------------------
drop policy if exists "questions_select_editors" on public.questions;
create policy "questions_select_editors" on public.questions
  for select to authenticated
  using (public.can_edit_quiz(quiz_id));

drop policy if exists "alternatives_select_editors" on public.alternatives;
create policy "alternatives_select_editors" on public.alternatives
  for select to authenticated
  using (exists (select 1 from public.questions q
                  where q.id = question_id and public.can_edit_quiz(q.quiz_id)));

drop policy if exists "answer_keys_select_editors" on public.question_answer_keys;
create policy "answer_keys_select_editors" on public.question_answer_keys
  for select to authenticated
  using (exists (select 1 from public.questions q
                  where q.id = question_id and public.can_edit_quiz(q.quiz_id)));

-- -----------------------------------------------------------------------------
-- rooms / participants — membros da sala (anfitrião, participantes, admin)
-- -----------------------------------------------------------------------------
drop policy if exists "rooms_select_members" on public.rooms;
create policy "rooms_select_members" on public.rooms
  for select to authenticated
  using (public.is_room_member(id));

drop policy if exists "participants_select_members" on public.participants;
create policy "participants_select_members" on public.participants
  for select to authenticated
  using (public.is_room_member(room_id));

-- -----------------------------------------------------------------------------
-- answers — a própria resposta, ou anfitrião/admin
-- -----------------------------------------------------------------------------
drop policy if exists "answers_select_own_or_host" on public.answers;
create policy "answers_select_own_or_host" on public.answers
  for select to authenticated
  using (public.is_room_host(room_id)
         or exists (select 1 from public.participants p
                     where p.id = participant_id and p.user_id = auth.uid()));

-- -----------------------------------------------------------------------------
-- quiz_attempts / quiz_attempt_answers — dono ou admin
-- -----------------------------------------------------------------------------
drop policy if exists "attempts_select_own_or_admin" on public.quiz_attempts;
create policy "attempts_select_own_or_admin" on public.quiz_attempts
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists "attempt_answers_select_own_or_admin" on public.quiz_attempt_answers;
create policy "attempt_answers_select_own_or_admin" on public.quiz_attempt_answers
  for select to authenticated
  using (public.is_admin()
         or exists (select 1 from public.quiz_attempts a where a.id = attempt_id and a.user_id = auth.uid()));

-- -----------------------------------------------------------------------------
-- user_scores — dono ou admin (rankings agregados vêm da RPC get_ranking)
-- -----------------------------------------------------------------------------
drop policy if exists "scores_select_own_or_admin" on public.user_scores;
create policy "scores_select_own_or_admin" on public.user_scores
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- -----------------------------------------------------------------------------
-- activity_logs — próprio histórico ou admin
-- -----------------------------------------------------------------------------
drop policy if exists "logs_select_own_or_admin" on public.activity_logs;
create policy "logs_select_own_or_admin" on public.activity_logs
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- =============================================================================
-- STORAGE
--   quiz-media: capas e imagens de perguntas (escrita: apresentadores/admin)
--   avatars:    fotos de perfil (escrita: o próprio usuário)
-- Arquivos são gravados em <uid>/<arquivo>. Leitura pública via URL.
-- =============================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('quiz-media', 'quiz-media', true, 5242880, array['image/png', 'image/jpeg', 'image/webp', 'image/gif']),
  ('avatars',    'avatars',    true, 2097152, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "quiz_media_insert" on storage.objects;
create policy "quiz_media_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'quiz-media'
              and public.is_presenter()
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "quiz_media_select_own" on storage.objects;
create policy "quiz_media_select_own" on storage.objects
  for select to authenticated
  using (bucket_id = 'quiz-media'
         and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

drop policy if exists "quiz_media_delete" on storage.objects;
create policy "quiz_media_delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'quiz-media'
         and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

drop policy if exists "avatars_insert" on storage.objects;
create policy "avatars_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'avatars'
              and public.is_active_user()
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "avatars_select_own" on storage.objects;
create policy "avatars_select_own" on storage.objects
  for select to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "avatars_delete_own" on storage.objects;
create policy "avatars_delete_own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

-- =============================================================================
-- REALTIME (Postgres Changes respeita as policies de SELECT acima)
-- =============================================================================
do $$
begin
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'rooms') then
    alter publication supabase_realtime add table public.rooms;
  end if;
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'participants') then
    alter publication supabase_realtime add table public.participants;
  end if;
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'answers') then
    alter publication supabase_realtime add table public.answers;
  end if;
end $$;

-- DELETE de participantes (remoção no lobby) precisa da linha antiga completa
alter table public.participants replica identity full;
