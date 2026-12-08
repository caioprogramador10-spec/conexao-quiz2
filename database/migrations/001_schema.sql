-- =============================================================================
-- QUIZ CORPORATIVO — 001_schema.sql
-- Estrutura de tabelas, tipos, constraints e índices.
-- Execute as migrations em ordem (001 → 006) no SQL Editor do Supabase.
-- =============================================================================

create extension if not exists pgcrypto;

-- -----------------------------------------------------------------------------
-- Tipos enumerados
-- -----------------------------------------------------------------------------
do $$ begin
  create type public.app_role as enum ('admin', 'presenter', 'participant');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.quiz_status as enum ('draft', 'published', 'archived');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.question_type as enum ('multiple_choice', 'true_false', 'image');
exception when duplicate_object then null; end $$;

do $$ begin
  -- lobby → question → reveal → leaderboard → question ... → finished
  create type public.room_status as enum ('lobby', 'question', 'reveal', 'leaderboard', 'finished', 'cancelled');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.attempt_status as enum ('in_progress', 'completed', 'abandoned');
exception when duplicate_object then null; end $$;

-- -----------------------------------------------------------------------------
-- Domínios de e-mail autorizados
-- -----------------------------------------------------------------------------
create table if not exists public.allowed_email_domains (
  id          uuid primary key default gen_random_uuid(),
  domain      text not null,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  created_by  uuid references auth.users(id) on delete set null,
  constraint allowed_email_domains_domain_format
    check (domain ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$')
);
create unique index if not exists allowed_email_domains_domain_uq
  on public.allowed_email_domains (lower(domain));

-- -----------------------------------------------------------------------------
-- Configurações gerais da plataforma (chave/valor)
-- -----------------------------------------------------------------------------
create table if not exists public.app_settings (
  key         text primary key,
  value       jsonb not null,
  updated_at  timestamptz not null default now(),
  updated_by  uuid references auth.users(id) on delete set null
);

-- -----------------------------------------------------------------------------
-- Perfis (1:1 com auth.users)
-- -----------------------------------------------------------------------------
create table if not exists public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  email         text not null unique,
  full_name     text not null default '',
  display_name  text not null default '',
  avatar_url    text,
  role          public.app_role not null default 'participant',
  active        boolean not null default true,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  last_seen_at  timestamptz,
  constraint profiles_display_name_len check (char_length(display_name) <= 40),
  constraint profiles_full_name_len check (char_length(full_name) <= 120)
);
create index if not exists profiles_role_idx on public.profiles (role);

-- -----------------------------------------------------------------------------
-- Quizzes
-- -----------------------------------------------------------------------------
create table if not exists public.quizzes (
  id              uuid primary key default gen_random_uuid(),
  title           text not null,
  description     text not null default '',
  cover_url       text,
  status          public.quiz_status not null default 'draft',
  allow_review    boolean not null default true,
  question_count  integer not null default 0,
  created_by      uuid not null references public.profiles(id) on delete restrict,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  published_at    timestamptz,
  constraint quizzes_title_len check (char_length(title) between 3 and 120),
  constraint quizzes_description_len check (char_length(description) <= 1000)
);
create index if not exists quizzes_status_idx on public.quizzes (status);
create index if not exists quizzes_created_by_idx on public.quizzes (created_by);

-- -----------------------------------------------------------------------------
-- Perguntas
-- -----------------------------------------------------------------------------
create table if not exists public.questions (
  id          uuid primary key default gen_random_uuid(),
  quiz_id     uuid not null references public.quizzes(id) on delete cascade,
  position    integer not null,
  type        public.question_type not null default 'multiple_choice',
  prompt      text not null,
  image_url   text,
  time_limit  integer not null default 20,
  points      integer not null default 1000,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint questions_time_limit_chk check (time_limit in (5, 10, 15, 20, 30, 45, 60)),
  constraint questions_points_chk check (points between 0 and 2000),
  constraint questions_prompt_len check (char_length(prompt) between 1 and 300),
  constraint questions_position_chk check (position >= 0),
  constraint questions_quiz_position_uq unique (quiz_id, position) deferrable initially deferred
);
create index if not exists questions_quiz_idx on public.questions (quiz_id, position);

-- -----------------------------------------------------------------------------
-- Alternativas (SEM a indicação de correta — ela fica em question_answer_keys)
-- -----------------------------------------------------------------------------
create table if not exists public.alternatives (
  id           uuid primary key default gen_random_uuid(),
  question_id  uuid not null references public.questions(id) on delete cascade,
  position     integer not null,
  text         text not null,
  constraint alternatives_text_len check (char_length(text) between 1 and 120),
  constraint alternatives_position_chk check (position between 0 and 5),
  constraint alternatives_question_position_uq unique (question_id, position) deferrable initially deferred
);
create index if not exists alternatives_question_idx on public.alternatives (question_id);

-- -----------------------------------------------------------------------------
-- Gabarito (protegido por RLS: somente editores do quiz)
-- -----------------------------------------------------------------------------
create table if not exists public.question_answer_keys (
  question_id     uuid primary key references public.questions(id) on delete cascade,
  alternative_id  uuid not null references public.alternatives(id) on delete cascade
);

-- -----------------------------------------------------------------------------
-- Salas (partidas ao vivo)
-- -----------------------------------------------------------------------------
create table if not exists public.rooms (
  id                      uuid primary key default gen_random_uuid(),
  quiz_id                 uuid not null references public.quizzes(id) on delete restrict,
  quiz_title              text not null,
  host_id                 uuid not null references public.profiles(id) on delete restrict,
  pin                     char(6) not null,
  status                  public.room_status not null default 'lobby',
  current_question_index  integer not null default -1,
  total_questions         integer not null default 0,
  question_started_at     timestamptz,
  question_ends_at        timestamptz,
  created_at              timestamptz not null default now(),
  started_at              timestamptz,
  finished_at             timestamptz,
  updated_at              timestamptz not null default now(),
  constraint rooms_pin_format check (pin ~ '^[0-9]{6}$')
);
-- PIN único apenas entre salas ainda abertas
create unique index if not exists rooms_open_pin_uq
  on public.rooms (pin) where status not in ('finished', 'cancelled');
create index if not exists rooms_host_idx on public.rooms (host_id, created_at desc);
create index if not exists rooms_quiz_idx on public.rooms (quiz_id);

-- -----------------------------------------------------------------------------
-- Participantes de uma sala
-- -----------------------------------------------------------------------------
create table if not exists public.participants (
  id                 uuid primary key default gen_random_uuid(),
  room_id            uuid not null references public.rooms(id) on delete cascade,
  user_id            uuid not null references public.profiles(id) on delete cascade,
  display_name       text not null,
  score              integer not null default 0,
  correct_count      integer not null default 0,
  total_response_ms  bigint not null default 0,
  last_points        integer not null default 0,
  last_correct       boolean,
  joined_at          timestamptz not null default now(),
  last_seen_at       timestamptz not null default now(),
  constraint participants_room_user_uq unique (room_id, user_id),
  constraint participants_display_name_len check (char_length(display_name) between 2 and 24)
);
create index if not exists participants_room_idx on public.participants (room_id);
create index if not exists participants_user_idx on public.participants (user_id);

-- -----------------------------------------------------------------------------
-- Respostas das partidas ao vivo (uma por participante por pergunta)
-- -----------------------------------------------------------------------------
create table if not exists public.answers (
  id              uuid primary key default gen_random_uuid(),
  room_id         uuid not null references public.rooms(id) on delete cascade,
  participant_id  uuid not null references public.participants(id) on delete cascade,
  question_id     uuid not null references public.questions(id) on delete cascade,
  alternative_id  uuid references public.alternatives(id) on delete set null,
  is_correct      boolean not null,
  points          integer not null default 0,
  response_ms     integer not null,
  answered_at     timestamptz not null default now(),
  constraint answers_participant_question_uq unique (participant_id, question_id)
);
create index if not exists answers_room_question_idx on public.answers (room_id, question_id);

-- -----------------------------------------------------------------------------
-- Tentativas do modo individual
-- -----------------------------------------------------------------------------
create table if not exists public.quiz_attempts (
  id                           uuid primary key default gen_random_uuid(),
  quiz_id                      uuid not null references public.quizzes(id) on delete cascade,
  quiz_title                   text not null,
  user_id                      uuid not null references public.profiles(id) on delete cascade,
  status                       public.attempt_status not null default 'in_progress',
  current_index                integer not null default 0,
  current_question_started_at  timestamptz,
  total_questions              integer not null default 0,
  score                        integer not null default 0,
  correct_count                integer not null default 0,
  total_response_ms            bigint not null default 0,
  started_at                   timestamptz not null default now(),
  finished_at                  timestamptz
);
create index if not exists quiz_attempts_user_idx on public.quiz_attempts (user_id, started_at desc);
create index if not exists quiz_attempts_quiz_idx on public.quiz_attempts (quiz_id);
-- No máximo uma tentativa em andamento por usuário/quiz
create unique index if not exists quiz_attempts_one_open_uq
  on public.quiz_attempts (user_id, quiz_id) where status = 'in_progress';

create table if not exists public.quiz_attempt_answers (
  id              uuid primary key default gen_random_uuid(),
  attempt_id      uuid not null references public.quiz_attempts(id) on delete cascade,
  question_id     uuid not null references public.questions(id) on delete cascade,
  alternative_id  uuid references public.alternatives(id) on delete set null,
  is_correct      boolean not null,
  points          integer not null default 0,
  response_ms     integer not null,
  timed_out       boolean not null default false,
  answered_at     timestamptz not null default now(),
  constraint quiz_attempt_answers_uq unique (attempt_id, question_id)
);
create index if not exists quiz_attempt_answers_attempt_idx on public.quiz_attempt_answers (attempt_id);

-- -----------------------------------------------------------------------------
-- Pontuações consolidadas (uma linha por jogo concluído) — base dos rankings
-- -----------------------------------------------------------------------------
create table if not exists public.user_scores (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references public.profiles(id) on delete cascade,
  source          text not null check (source in ('live', 'solo')),
  quiz_id         uuid references public.quizzes(id) on delete set null,
  quiz_title      text not null,
  room_id         uuid references public.rooms(id) on delete set null,
  attempt_id      uuid references public.quiz_attempts(id) on delete set null,
  points          integer not null default 0,
  correct_count   integer not null default 0,
  question_count  integer not null default 0,
  final_position  integer,
  counts_for_ranking boolean not null default true,
  created_at      timestamptz not null default now(),
  constraint user_scores_room_uq unique (user_id, room_id),
  constraint user_scores_attempt_uq unique (attempt_id)
);
create index if not exists user_scores_user_idx on public.user_scores (user_id, created_at desc);
create index if not exists user_scores_created_idx on public.user_scores (created_at);
create index if not exists user_scores_quiz_idx on public.user_scores (quiz_id);

-- -----------------------------------------------------------------------------
-- Log de atividades (auditoria)
-- -----------------------------------------------------------------------------
create table if not exists public.activity_logs (
  id           bigint generated always as identity primary key,
  user_id      uuid references public.profiles(id) on delete set null,
  action       text not null,
  entity_type  text,
  entity_id    uuid,
  metadata     jsonb not null default '{}'::jsonb,
  created_at   timestamptz not null default now()
);
create index if not exists activity_logs_user_idx on public.activity_logs (user_id, created_at desc);
create index if not exists activity_logs_created_idx on public.activity_logs (created_at desc);
