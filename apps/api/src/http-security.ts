$code = @'
import type {IncomingMessage, ServerResponse} from 'node:http';

/** CORS allowlist parsed once at process start from SCC_CORS_ORIGINS. */
export type CorsConfig = {
  origins: ReadonlySet<string>;
};

/**
 * Parse comma-separated origins. Rejects wildcards and non-http(s) values.
 * Empty / missing env -> empty set (no Access-Control-Allow-Origin emitted).
 */
export function parseCorsOrigins(raw: string | undefined): CorsConfig {
  const origins = new Set<string>();
  for (const part of (raw ?? '').split(',')) {
    const o = part.trim();
    if (!o) continue;
    if (o === '*') continue;
    // Exact origin only: scheme://host[:port] - no path, no trailing slash
    if (!/^https?:\/\/[A-Za-z0-9.-]+(?::\d+)?$/i.test(o)) continue;
    origins.add(o);
  }
  return {origins};
}

/**
 * Apply baseline security headers to every response, and CORS when Origin is allowlisted.
 * Call at the very start of the request handler, before any early route returns.
 *
 * @returns 'preflight' when OPTIONS was answered with 204 (caller must return).
 * @returns 'continue' when the request should proceed to route handling.
 */
export function applySecurityHeaders(
  req: IncomingMessage,
  res: ServerResponse,
  cors: CorsConfig,
): 'preflight' | 'continue' {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader(
    'Content-Security-Policy',
    "default-src 'none'; frame-ancestors 'none'; base-uri 'none'",
  );
  res.setHeader('Permissions-Policy', 'geolocation=(), microphone=(), camera=()');

  const originHeader = req.headers.origin;
  const origin = typeof originHeader === 'string' ? originHeader : null;
  const allowed = origin && cors.origins.has(origin) ? origin : null;

  if (allowed) {
    res.setHeader('Access-Control-Allow-Origin', allowed);
    res.setHeader('Vary', 'Origin');
    res.setHeader('Access-Control-Allow-Credentials', 'true');
    res.setHeader(
      'Access-Control-Allow-Headers',
      'Authorization, Content-Type, Accept',
    );
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    res.setHeader('Access-Control-Max-Age', '600');
  }

  if (req.method === 'OPTIONS') {
    if (allowed) {
      res.writeHead(204);
      res.end();
      return 'preflight';
    }
  }

  return 'continue';
}
'@

# ถ้า here-string ยังพังในคอนโซล: เปิด notepad แล้ววางเนื้อหาด้านบน บันทึกแทน
$utf8 = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText("$PWD\apps\api\src\http-security.ts", $code, $utf8)

# ตรวจว่าถูก
Select-String -Path apps\api\src\http-security.ts -Pattern "export function applySecurityHeaders|\(\\?\:\\\\d\+\)\?"
Get-Content apps\api\src\http-security.ts -TotalCount 3