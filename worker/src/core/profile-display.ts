export interface CompactProfileDisplay {
  title: string;
  subtitle: string | null;
}

export function buildCompactProfileDisplay(
  name: string | null | undefined,
  username: string,
): CompactProfileDisplay {
  const trimmed = name?.trim();
  if (trimmed) {
    return { title: trimmed, subtitle: username };
  }
  return { title: username, subtitle: null };
}
