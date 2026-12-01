export const marker = 'yap-pagination-lab-v1';
export const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function literal(value) {
  return `'${String(value).replaceAll("'", "''")}'`;
}
