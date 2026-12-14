import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.1/+esm';
import { SUPABASE_URL, SUPABASE_ANON_KEY } from './config.js';

export const configured = /^https:\/\//.test(SUPABASE_URL) && SUPABASE_ANON_KEY.length > 20;
export const sb = configured ? createClient(SUPABASE_URL, SUPABASE_ANON_KEY) : null;

export const displayName = u =>
  (u?.user_metadata?.username || u?.email?.split('@')[0] || 'Jogador').trim();

/* Usado nas páginas de jogo: sem login, volta para a tela de entrada. */
export async function requireUser() {
  if (!sb) { location.replace('/'); return null; }
  const { data: { session } } = await sb.auth.getSession();
  if (!session) { location.replace('/?next=' + encodeURIComponent(location.pathname + location.search)); return null; }
  return session.user;
}

const ERR = [
  [/invalid login credentials/i, 'E-mail ou senha incorretos.'],
  [/email not confirmed/i, 'Confirme seu e-mail antes de entrar. Veja sua caixa de entrada.'],
  [/already registered|already exists/i, 'Este e-mail já tem uma conta. Tente entrar.'],
  [/password should be at least|weak password/i, 'A senha precisa ter pelo menos 6 caracteres.'],
  [/rate limit|too many/i, 'Muitas tentativas. Espere um pouco e tente de novo.'],
  [/invalid email|unable to validate email/i, 'Esse e-mail não parece válido.'],
  [/same password|different from the old/i, 'A nova senha precisa ser diferente da antiga.'],
  [/failed to fetch|network/i, 'Sem conexão com o servidor. Verifique sua internet.'],
];
export const traduz = e => (ERR.find(([r]) => r.test(e?.message || '')) || [0, 'Algo deu errado: ' + (e?.message || 'tente de novo.')])[1];
