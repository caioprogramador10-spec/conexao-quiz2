/**
 * Upload de imagens para o Supabase Storage.
 * Caminho sempre em <uid>/<arquivo> (exigido pelas policies do bucket).
 */
import { supabase, toAppError, AppError } from './supabase.js';

const ALLOWED = ['image/png', 'image/jpeg', 'image/webp', 'image/gif'];

/**
 * @param {'quiz-media'|'avatars'} bucket
 * @param {File} file
 * @param {string} userId
 * @param {number} maxMb
 * @returns {Promise<string>} URL pública
 */
export async function uploadImage(bucket, file, userId, maxMb = 5) {
  if (!file) throw new AppError('Selecione uma imagem.');
  if (!ALLOWED.includes(file.type)) throw new AppError('Formato não suportado. Use PNG, JPG, WEBP ou GIF.');
  if (file.size > maxMb * 1024 * 1024) throw new AppError(`A imagem deve ter no máximo ${maxMb} MB.`);

  const ext = (file.name.split('.').pop() || 'png').toLowerCase().replace(/[^a-z0-9]/g, '');
  const path = `${userId}/${Date.now()}-${crypto.randomUUID().slice(0, 8)}.${ext}`;
  const { error } = await supabase.storage.from(bucket).upload(path, file, {
    cacheControl: '31536000',
    upsert: false,
    contentType: file.type,
  });
  if (error) throw toAppError(error);
  return supabase.storage.from(bucket).getPublicUrl(path).data.publicUrl;
}
