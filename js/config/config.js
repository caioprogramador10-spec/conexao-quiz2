/**
 * Configuração pública do front-end.
 *
 * Preencha com os dados de Project Settings → API do seu projeto Supabase:
 *   - SUPABASE_URL:      "Project URL"
 *   - SUPABASE_ANON_KEY: chave "anon / public" (é pública por natureza; a
 *                        segurança vem das políticas RLS e RPCs do banco)
 *
 * ⚠ NUNCA coloque a chave service_role aqui nem em nenhum arquivo do front-end.
 */
export const CONFIG = Object.freeze({
  SUPABASE_URL: "https://apwmkuwxlqnpwbqqlhcs.supabase.co",
  SUPABASE_ANON_KEY: "sb_publishable_0YF9yTEmX60lb6BBtpe35g_sBaXlmcn",

  /** Nome exibido na interface */
  APP_NAME: "Conexão Quiz",

  /**
   * E-mail da conta do administrador (criada em Authentication → Users → Add user).
   * Na tela de login o administrador digita só a senha. A SENHA NÃO FICA AQUI.
   */
  ADMIN_EMAIL: "admin@conexaorastreadores.com.br",
});
