-- =============================================================================
-- QUIZ CORPORATIVO — seed.sql
-- Configuração inicial. Execute DEPOIS das migrations 001 a 006.
-- ⚠ Troque 'empresa.com.br' pelo domínio real da sua empresa ANTES de rodar.
-- Não há dados fictícios de usuários/partidas: tudo é criado pelo uso real.
-- =============================================================================

-- 1) Domínio corporativo autorizado
insert into public.allowed_email_domains (domain)
values ('empresa.com.br')
on conflict do nothing;

-- 2) Configurações gerais
insert into public.app_settings (key, value) values
  ('org_name', to_jsonb('Minha Empresa'::text)),
  ('timezone', to_jsonb('America/Sao_Paulo'::text))
on conflict (key) do nothing;

-- 3) Primeiro administrador
-- Crie a conta em Authentication → Users → Add user (e-mail = ADMIN_EMAIL do
-- js/config/config.js, senha do administrador, "Auto Confirm User" marcado).
-- Isso cria o perfil automaticamente. Depois execute, trocando o e-mail:
--
--   update public.profiles set role = 'admin' where email = 'admin@empresa.com.br';
--
-- (No SQL Editor auth.uid() é nulo, por isso o trigger de proteção permite.)
-- A partir daí, novas permissões são dadas pela tela Administração.
