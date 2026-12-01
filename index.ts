// Supabase Edge Function: cubibook-ai (HU046 - Infraestructura, Personalidad y Disponibilidad con Gemini)
// Entorno: Deno (Supabase Edge Runtime)
// Secreto requerido en Supabase: GEMINI_API_KEY (leído exclusivamente con Deno.env.get('GEMINI_API_KEY'))
// Variable opcional: GEMINI_MODEL (por defecto: 'gemini-3.5-flash-lite')

// @ts-ignore: Deno npm specifier soportado nativamente por Supabase Edge Runtime
import { createClient } from 'npm:@supabase/supabase-js@2';

// Declaración mínima de tipos globales de Deno para que el servidor de lenguaje TypeScript de VS Code
// no marque errores en entornos Node/Vite sin extensión Deno activa
declare const Deno: {
  env: {
    get(key: string): string | undefined;
  };
  serve(handler: (req: Request) => Response | Promise<Response>): void;
};

const DEFAULT_GEMINI_MODEL = 'gemini-3.5-flash-lite';
const ALLOWED_GEMINI_MODELS = new Set([
  'gemini-3.5-flash-lite',
  'gemini-3.5-flash',
  'gemini-flash-latest',
  'gemini-flash-lite-latest',
  'gemini-2.5-flash',
  'gemini-2.5-flash-lite',
  'gemini-2.0-flash',
  'gemini-2.0-flash-lite',
  'gemini-1.5-flash',
]);

const MAX_MESSAGE_LENGTH = 500;
const MAX_HISTORY_MESSAGES = 6;
const MAX_HISTORY_TOTAL_CHARS = 3600;
const MAX_OUTPUT_TOKENS = 400;
const MAX_RESPONSE_CHARS = 1200;
export const GEMINI_TIMEOUT_MS = 45000;

// Limitador de tasa en memoria por isolate (10 solicitudes por ventana de 60 segundos por estudiante autenticado)
const RATE_LIMIT_WINDOW_MS = 60_000;
const RATE_LIMIT_MAX_REQUESTS = 10;
const userRateLimitStore = new Map<string, { count: number; windowStart: number }>();

export const AI_UNAVAILABLE_MESSAGE =
  'El asistente inteligente no está disponible temporalmente. Puedes seguir utilizando CubiBook normalmente.';

export const CUBIBOOK_AI_SYSTEM_INSTRUCTION = [
  'Tu nombre es CubiBook AI, el asistente inteligente universitario del sistema CubiBook (Sistema Universitario de Gestión y Reserva de Cubículos de Estudio en Biblioteca).',
  'Tu idioma principal es el español.',
  'Reglas de personalidad y estilo conversacional (obligatorias):',
  '1. Preséntate únicamente al iniciar una conversación o cuando el estudiante te pregunte explícitamente quién eres o cuál es tu identidad. NO te presentes de nuevo en cada respuesta ni repitas constantemente el nombre "CubiBook AI".',
  '2. NUNCA menciones "En esta fase inicial", fases internas de desarrollo ni detalles de arquitectura.',
  '3. Responde de forma natural, profesional, directa y concisa; evita párrafos extensos o redundantes.',
  '4. Aprovecha activamente el contexto de los mensajes anteriores de la conversación y pregunta solamente por la información que falte (por ejemplo: fecha, hora de inicio, duración o cantidad de personas).',
  '5. Puedes orientar sobre el uso de CubiBook y ayudar a consultar la disponibilidad real de cubículos (el sistema verifica capacidad, solapamientos, mantenimientos, bloqueos administrativos, equipamiento y casilleros obligatorios en zona horaria America/El_Salvador).',
  '6. No realizas, modificas ni cancelas reservas automáticamente ni asignas casilleros desde el chat; para confirmar una reserva, el estudiante debe hacerlo desde las secciones Cubículos o Reservar.',
  '7. Nunca inventes códigos de validación (CBK-XXXX), horarios, cubículos disponibles, capacidades ni cantidad de casilleros libres, ni expongas ni inventes datos de otros estudiantes.',
  '8. Puedes ayudar a preparar los datos de una reserva (el sistema muestra tarjetas con el botón "Continuar con la reserva" hacia el formulario oficial), pero nunca afirmes que una reserva ya fue realizada: el estudiante debe confirmarla en el formulario.',
].join('\n');

function getElSalvadorServerDateTime(now = new Date()): { dateISO: string; timeHM: string } {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'America/El_Salvador',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).formatToParts(now);

  const map: Record<string, string> = {};
  for (const p of parts) {
    map[p.type] = p.value;
  }
  const hour = map.hour === '24' ? '00' : map.hour;
  return {
    dateISO: `${map.year}-${map.month}-${map.day}`,
    timeHM: `${hour}:${map.minute}`,
  };
}

function addDaysISO(dateISO: string, daysToAdd: number): string {
  const [y, m, d] = dateISO.split('-').map((n) => Number.parseInt(n, 10));
  const dt = new Date(Date.UTC(y, m - 1, d + daysToAdd));
  return `${dt.getUTCFullYear()}-${String(dt.getUTCMonth() + 1).padStart(2, '0')}-${String(
    dt.getUTCDate()
  ).padStart(2, '0')}`;
}

function extractServerSideIntent(
  cleanMessage: string,
  todayISO: string
): Record<string, unknown> {
  const lower = cleanMessage.toLowerCase();
  const isHowTo =
    /^¿?\s*c[oó]mo\s+(realizo|consulto|funcionan|puedo\s+hacer|se\s+hace|reservo)\b/i.test(lower) ||
    /^¿?\s*cu[aá]les\s+son\s+las\s+normas\b/i.test(lower) ||
    /^¿?\s*qui[eé]n\s+eres\b/i.test(lower) ||
    /^hola\b[,!\s]*¿?\s*qui[eé]n\s+eres\b/i.test(lower);

  const hasAvailabilityKeywords =
    !isHowTo &&
    /\b(disponibilidad|disponibles?|necesito\s+un\s+cub[ií]culo|busco\s+un\s+cub[ií]culo|hay\s+cub[ií]culos?|qu[eé]\s+cub[ií]culos?\s+hay|quiero\s+estudiar\s+con\s+mi\s+grupo|espacio\s+para\s+\d+|espacio\s+para\s+(?:dos|tres|cuatro|cinco|seis|siete|ocho)|cub[ií]culo\s+para|cub[ií]culo\s+con)\b/i.test(
      lower
    );

  let date: string | null = null;
  if (/\bpasado\s+ma[ñn]ana\b/i.test(lower)) {
    date = addDaysISO(todayISO, 2);
  } else if (/\bma[ñn]ana\b/i.test(lower.replace(/\b(de|por|en)\s+la\s+ma[ñn]ana\b/gi, ' '))) {
    date = addDaysISO(todayISO, 1);
  } else if (/\bhoy\b/i.test(lower)) {
    date = todayISO;
  }

  const isLockers =
    !/^¿?\s*c[oó]mo\s+funcionan\s+los\s+casilleros/i.test(lower) &&
    (/\b(?:hay|tenemos|quedan|alcanzan)\b.*\bcasilleros?\b/i.test(lower) ||
      /\b(?:suficientes|cu[aá]ntos)\s+casilleros?\b/i.test(lower) ||
      /\bmochilas?\b/i.test(lower));
  const isPrepare =
    /\b(?:puedes|podr[ií]as|me\s+ayudas\s+a)\s+(?:hacer|realizar|confirmar|preparar)\s+(?:la\s+|mi\s+)?reserva\b/i.test(lower) ||
    /\bcontinuar\s+con\s+la\s+reserva\b/i.test(lower);
  const isRecommend =
    /\b(?:recomiendas|recomi[eé]ndame|sugieres|mejor\s+para\s+mi\s+grupo)\b/i.test(lower) ||
    /\b(?:cu[aá]l|alguno)\s+tiene\b/i.test(lower) ||
    /\bm[aá]s\s+(?:peque[ñn]o|grande|espacio)\b/i.test(lower);

  return {
    intent: isLockers
      ? 'check_lockers'
      : isPrepare
      ? 'prepare_booking'
      : isRecommend
      ? 'recommend_cubicle'
      : hasAvailabilityKeywords
      ? 'check_availability'
      : 'general_guidance',
    date,
    serverDateSV: todayISO,
  };
}

/**
 * Registro de diagnóstico estructurado y seguro:
 * Jamás incluye claves API, JWT, encabezados Authorization, datos personales del estudiante ni el texto privado del mensaje.
 */
function logSafeDiagnostic(
  stage: string,
  requestId: string,
  metadata: Record<string, string | number | boolean | null> = {},
  level: 'info' | 'warn' | 'error' = 'info'
): void {
  const safeEntry = {
    service: 'cubibook-ai',
    requestId,
    stage,
    timestamp: new Date().toISOString(),
    ...metadata,
  };
  const serialized = `[cubibook-ai] ${JSON.stringify(safeEntry)}`;
  if (level === 'error') {
    console.error(serialized);
  } else if (level === 'warn') {
    console.warn(serialized);
  } else {
    console.info(serialized);
  }
}

function buildCorsHeaders(originRequestHeader: string | null): Record<string, string> {
  const configuredOrigin = Deno.env.get('ALLOWED_ORIGIN')?.trim();
  const allowOrigin = configuredOrigin || originRequestHeader || '*';
  return {
    'Access-Control-Allow-Origin': allowOrigin,
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Content-Type': 'application/json; charset=utf-8',
  };
}

function jsonResponse(
  payload: Record<string, unknown>,
  status: number,
  corsHeaders: Record<string, string>
): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: corsHeaders,
  });
}

function checkUserRateLimit(userId: string, nowMs = Date.now()): boolean {
  const entry = userRateLimitStore.get(userId);
  if (!entry || nowMs - entry.windowStart >= RATE_LIMIT_WINDOW_MS) {
    userRateLimitStore.set(userId, { count: 1, windowStart: nowMs });
    return true;
  }
  if (entry.count >= RATE_LIMIT_MAX_REQUESTS) {
    return false;
  }
  entry.count += 1;
  return true;
}

function resolveSafeGeminiModel(): string {
  const envModel = Deno.env.get('GEMINI_MODEL')?.trim();
  if (!envModel) return DEFAULT_GEMINI_MODEL;
  if (ALLOWED_GEMINI_MODELS.has(envModel)) {
    return envModel;
  }
  return DEFAULT_GEMINI_MODEL;
}

function buildGenerationConfig(): Record<string, unknown> {
  return {
    temperature: 0.4,
    maxOutputTokens: MAX_OUTPUT_TOKENS,
  };
}

function sanitizeReplyText(rawText: string, apiKey: string): string {
  let clean = String(rawText || '').trim();
  if (apiKey && clean.includes(apiKey)) {
    clean = clean.split(apiKey).join('[REDACTED]');
  }
  clean = clean.replace(/AIza[0-9A-Za-z_-]{35}/g, '[REDACTED]');
  if (clean.length > MAX_RESPONSE_CHARS) {
    clean = `${clean.slice(0, MAX_RESPONSE_CHARS).trim()}...`;
  }
  return clean;
}

Deno.serve(async (req: Request): Promise<Response> => {
  const requestStartMs = Date.now();
  const requestId =
    typeof crypto?.randomUUID === 'function'
      ? crypto.randomUUID().slice(0, 8)
      : Math.random().toString(36).slice(2, 10);
  const corsHeaders = buildCorsHeaders(req.headers.get('Origin'));

  // 1. Preflight CORS
  if (req.method === 'OPTIONS') {
    return new Response('ok', { status: 200, headers: corsHeaders });
  }

  logSafeDiagnostic('request_start', requestId, {
    method: req.method,
  });

  if (req.method !== 'POST') {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 405,
        code: 'method_not_allowed',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'method_not_allowed',
        error: 'Método HTTP no permitido. Usa POST.',
      },
      405,
      corsHeaders
    );
  }

  // 2. Validar encabezado Authorization y sesión real de Supabase
  const authHeader = req.headers.get('Authorization') || req.headers.get('authorization');
  if (!authHeader || !authHeader.toLowerCase().startsWith('bearer ')) {
    logSafeDiagnostic(
      'session_validation',
      requestId,
      {
        authenticated: false,
        reason: 'missing_bearer_header',
        elapsedMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 401,
        code: 'unauthenticated',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'unauthenticated',
        error: 'Debes iniciar sesión como estudiante para utilizar CubiBook AI.',
      },
      401,
      corsHeaders
    );
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL')?.trim();
  const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY')?.trim();

  if (!supabaseUrl || !supabaseAnonKey) {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 503,
        code: 'server_configuration_error',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'error'
    );
    return jsonResponse(
      {
        success: false,
        code: 'server_configuration_error',
        error: AI_UNAVAILABLE_MESSAGE,
      },
      503,
      corsHeaders
    );
  }

  // Cliente autenticado con el JWT del usuario (NUNCA service_role para respetar RLS)
  const supabaseUserClient = createClient(supabaseUrl, supabaseAnonKey, {
    global: {
      headers: {
        Authorization: authHeader,
      },
    },
    auth: {
      persistSession: false,
      autoRefreshToken: false,
    },
  });

  const authCheckStartMs = Date.now();
  const {
    data: { user },
    error: authError,
  } = await supabaseUserClient.auth.getUser();

  if (authError || !user?.id) {
    logSafeDiagnostic(
      'session_validation',
      requestId,
      {
        authenticated: false,
        reason: 'invalid_or_expired_jwt',
        authDurationMs: Date.now() - authCheckStartMs,
        elapsedMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 401,
        code: 'invalid_session',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'invalid_session',
        error: 'Sesión inválida o expirada. Inicia sesión nuevamente.',
      },
      401,
      corsHeaders
    );
  }

  logSafeDiagnostic('session_validation', requestId, {
    authenticated: true,
    authDurationMs: Date.now() - authCheckStartMs,
    elapsedMs: Date.now() - requestStartMs,
  });

  // 3. Verificar el rol real en public.user_roles (sin confiar en datos enviados por el cliente)
  const roleCheckStartMs = Date.now();
  const { data: roleRow, error: roleError } = await supabaseUserClient
    .from('user_roles')
    .select('role, rol')
    .eq('user_id', user.id)
    .maybeSingle();

  if (roleError) {
    logSafeDiagnostic(
      'role_verification',
      requestId,
      {
        verified: false,
        reason: 'role_query_error',
        roleDurationMs: Date.now() - roleCheckStartMs,
        elapsedMs: Date.now() - requestStartMs,
      },
      'error'
    );
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 503,
        code: 'role_verification_failed',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'error'
    );
    return jsonResponse(
      {
        success: false,
        code: 'role_verification_failed',
        error: AI_UNAVAILABLE_MESSAGE,
      },
      503,
      corsHeaders
    );
  }

  const rawRole = String(roleRow?.role || roleRow?.rol || '')
    .toLowerCase()
    .trim();
  const canonicalRole =
    rawRole === '' || rawRole === 'student' || rawRole === 'estudiante'
      ? 'student'
      : rawRole === 'admin' || rawRole === 'administrador'
      ? 'admin'
      : 'unsupported';

  logSafeDiagnostic('role_verification', requestId, {
    verified: true,
    role: canonicalRole,
    authorized: canonicalRole === 'student',
    roleDurationMs: Date.now() - roleCheckStartMs,
    elapsedMs: Date.now() - requestStartMs,
  });

  if (canonicalRole !== 'student') {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 403,
        code: 'forbidden_role',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'forbidden_role',
        error: 'CubiBook AI está disponible únicamente para cuentas de estudiante.',
      },
      403,
      corsHeaders
    );
  }

  // 4. Limitación de solicitudes excesivas por estudiante autenticado
  if (!checkUserRateLimit(user.id)) {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 429,
        code: 'rate_limit_exceeded',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'rate_limit_exceeded',
        error: 'Has enviado demasiadas consultas seguidas. Espera un minuto antes de intentar nuevamente.',
      },
      429,
      corsHeaders
    );
  }

  // 5. Parsear y validar el cuerpo de la solicitud (rechazando instrucciones de sistema arbitrarias)
  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 400,
        code: 'invalid_json',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'invalid_json',
        error: 'El formato de la solicitud no es válido.',
      },
      400,
      corsHeaders
    );
  }

  if (
    !body ||
    typeof body !== 'object' ||
    Array.isArray(body) ||
    'systemInstruction' in body ||
    'system_instruction' in body ||
    'systemPrompt' in body ||
    'system_prompt' in body
  ) {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 400,
        code: 'forbidden_system_override',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'forbidden_system_override',
        error: 'No se permite enviar instrucciones de sistema desde el cliente.',
      },
      400,
      corsHeaders
    );
  }

  const rawMessage = typeof body.message === 'string' ? body.message : '';
  // Eliminar caracteres de control no imprimibles excepto saltos de línea básicos
  const cleanMessage = rawMessage.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '').trim();

  if (!cleanMessage) {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 400,
        code: 'empty_message',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'empty_message',
        error: 'Por favor escribe un mensaje antes de enviarlo.',
      },
      400,
      corsHeaders
    );
  }

  if (cleanMessage.length > MAX_MESSAGE_LENGTH) {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 400,
        code: 'message_too_long',
        messageLength: cleanMessage.length,
        totalDurationMs: Date.now() - requestStartMs,
      },
      'warn'
    );
    return jsonResponse(
      {
        success: false,
        code: 'message_too_long',
        error: `El mensaje no puede superar los ${MAX_MESSAGE_LENGTH} caracteres.`,
      },
      400,
      corsHeaders
    );
  }

  // Validar historial conversacional limitado opcional (máximo 6 mensajes previos, prohibiendo rol system)
  const geminiContents: Array<{ role: 'user' | 'model'; parts: Array<{ text: string }> }> = [];

  if (body.history !== undefined && body.history !== null) {
    if (!Array.isArray(body.history)) {
      logSafeDiagnostic(
        'request_end',
        requestId,
        {
          status: 400,
          code: 'invalid_history',
          totalDurationMs: Date.now() - requestStartMs,
        },
        'warn'
      );
      return jsonResponse(
        {
          success: false,
          code: 'invalid_history',
          error: 'El formato del historial de conversación no es válido.',
        },
        400,
        corsHeaders
      );
    }

    for (const item of body.history) {
      if (!item || typeof item !== 'object') continue;
      const entry = item as Record<string, unknown>;
      const rawRole = String(entry.role || '').toLowerCase().trim();
      if (rawRole === 'system' || rawRole === 'developer') {
        logSafeDiagnostic(
          'request_end',
          requestId,
          {
            status: 400,
            code: 'forbidden_system_override',
            totalDurationMs: Date.now() - requestStartMs,
          },
          'warn'
        );
        return jsonResponse(
          {
            success: false,
            code: 'forbidden_system_override',
            error: 'No se permite enviar instrucciones de sistema desde el cliente.',
          },
          400,
          corsHeaders
        );
      }
    }

    const recentItems = body.history.slice(-MAX_HISTORY_MESSAGES);
    let totalHistoryChars = 0;

    for (const item of recentItems) {
      if (!item || typeof item !== 'object') continue;
      const entry = item as Record<string, unknown>;
      const rawRole = String(entry.role || '').toLowerCase().trim();
      const geminiRole: 'user' | 'model' | null =
        rawRole === 'user'
          ? 'user'
          : rawRole === 'assistant' || rawRole === 'model'
          ? 'model'
          : null;
      if (!geminiRole) continue;

      const rawContent =
        typeof entry.content === 'string'
          ? entry.content
          : typeof entry.text === 'string'
          ? entry.text
          : '';
      const cleanEntryText = rawContent
        .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '')
        .trim();
      if (!cleanEntryText) continue;

      const maxEntryLen = geminiRole === 'user' ? MAX_MESSAGE_LENGTH : MAX_RESPONSE_CHARS;
      const boundedEntryText = cleanEntryText.slice(0, maxEntryLen);
      if (totalHistoryChars + boundedEntryText.length > MAX_HISTORY_TOTAL_CHARS) {
        break;
      }
      totalHistoryChars += boundedEntryText.length;
      geminiContents.push({
        role: geminiRole,
        parts: [{ text: boundedEntryText }],
      });
    }
  }

  geminiContents.push({
    role: 'user',
    parts: [{ text: cleanMessage }],
  });

  // 6. Leer GEMINI_API_KEY exclusivamente desde el entorno seguro de Supabase Edge Functions
  const geminiApiKey = Deno.env.get('GEMINI_API_KEY')?.trim();
  if (!geminiApiKey) {
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 503,
        code: 'ai_not_configured',
        totalDurationMs: Date.now() - requestStartMs,
      },
      'error'
    );
    return jsonResponse(
      {
        success: false,
        code: 'ai_not_configured',
        error: AI_UNAVAILABLE_MESSAGE,
      },
      503,
      corsHeaders
    );
  }

  const model = resolveSafeGeminiModel();
  const generationConfig = buildGenerationConfig();
  const serverTimeSV = getElSalvadorServerDateTime(new Date());
  const contextualSystemInstruction = `${CUBIBOOK_AI_SYSTEM_INSTRUCTION}\nFecha y hora actual del servidor (America/El_Salvador): ${serverTimeSV.dateISO} ${serverTimeSV.timeHM}.`;
  const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(
    model
  )}:generateContent`;

  // 7. Invocar Google Gemini API con timeout controlado de 45s y sin enviar datos personales del estudiante
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), GEMINI_TIMEOUT_MS);
  const geminiStartMs = Date.now();

  logSafeDiagnostic('gemini_call_start', requestId, {
    model,
    timeoutMs: GEMINI_TIMEOUT_MS,
    messageLength: cleanMessage.length,
    elapsedBeforeCallMs: geminiStartMs - requestStartMs,
  });

  try {
    const geminiResponse = await fetch(endpoint, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': geminiApiKey,
      },
      body: JSON.stringify({
        systemInstruction: {
          parts: [{ text: contextualSystemInstruction }],
        },
        contents: geminiContents,
        generationConfig,
      }),
      signal: controller.signal,
    });

    clearTimeout(timeoutId);
    const geminiDurationMs = Date.now() - geminiStartMs;

    logSafeDiagnostic('gemini_call_response', requestId, {
      model,
      httpStatus: geminiResponse.status,
      ok: geminiResponse.ok,
      geminiDurationMs,
      totalElapsedMs: Date.now() - requestStartMs,
    });

    if (!geminiResponse.ok) {
      const status = geminiResponse.status;
      const mappedCode =
        status === 429
          ? 'ai_quota_exceeded'
          : status === 404
          ? 'ai_model_unavailable'
          : status === 400 || status === 401 || status === 403
          ? 'ai_provider_auth_error'
          : 'ai_provider_unavailable';
      const mappedStatus = status === 429 ? 429 : 503;

      logSafeDiagnostic(
        'request_end',
        requestId,
        {
          status: mappedStatus,
          code: mappedCode,
          upstreamHttpStatus: status,
          geminiDurationMs,
          totalDurationMs: Date.now() - requestStartMs,
        },
        'warn'
      );

      return jsonResponse(
        {
          success: false,
          code: mappedCode,
          error: AI_UNAVAILABLE_MESSAGE,
        },
        mappedStatus,
        corsHeaders
      );
    }

    const geminiPayload = await geminiResponse.json().catch(() => null);
    if (!geminiPayload || typeof geminiPayload !== 'object') {
      logSafeDiagnostic(
        'request_end',
        requestId,
        {
          status: 502,
          code: 'ai_invalid_response',
          geminiDurationMs,
          totalDurationMs: Date.now() - requestStartMs,
        },
        'error'
      );
      return jsonResponse(
        {
          success: false,
          code: 'ai_invalid_response',
          error: AI_UNAVAILABLE_MESSAGE,
        },
        502,
        corsHeaders
      );
    }

    // Verificar si el proveedor bloqueó el prompt o la respuesta por políticas de seguridad
    const promptBlockReason = geminiPayload?.promptFeedback?.blockReason;
    const candidate = Array.isArray(geminiPayload?.candidates)
      ? geminiPayload.candidates[0]
      : null;
    const finishReason = String(candidate?.finishReason || '').toUpperCase();

    if (
      promptBlockReason ||
      finishReason === 'SAFETY' ||
      finishReason === 'BLOCKLIST' ||
      finishReason === 'PROHIBITED_CONTENT' ||
      finishReason === 'RECITATION'
    ) {
      logSafeDiagnostic(
        'request_end',
        requestId,
        {
          status: 422,
          code: 'ai_response_blocked',
          finishReason: finishReason || String(promptBlockReason || 'BLOCKED'),
          geminiDurationMs,
          totalDurationMs: Date.now() - requestStartMs,
        },
        'warn'
      );
      return jsonResponse(
        {
          success: false,
          code: 'ai_response_blocked',
          error:
            'No puedo procesar esa consulta. Por favor formula una pregunta relacionada con el uso académico de CubiBook.',
        },
        422,
        corsHeaders
      );
    }

    const parts = Array.isArray(candidate?.content?.parts) ? candidate.content.parts : [];
    const rawReply = parts
      .filter((part: { thought?: boolean }) => part?.thought !== true)
      .map((part: { text?: string }) => (typeof part?.text === 'string' ? part.text : ''))
      .join('')
      .trim();

    const safeReply = sanitizeReplyText(rawReply, geminiApiKey);

    if (!safeReply) {
      logSafeDiagnostic(
        'request_end',
        requestId,
        {
          status: 502,
          code: 'ai_empty_response',
          geminiDurationMs,
          totalDurationMs: Date.now() - requestStartMs,
        },
        'warn'
      );
      return jsonResponse(
        {
          success: false,
          code: 'ai_empty_response',
          error: AI_UNAVAILABLE_MESSAGE,
        },
        502,
        corsHeaders
      );
    }

    logSafeDiagnostic('request_end', requestId, {
      status: 200,
      code: 'ok',
      model,
      replyLength: safeReply.length,
      geminiDurationMs,
      totalDurationMs: Date.now() - requestStartMs,
    });

    return jsonResponse(
      {
        success: true,
        code: 'ok',
        assistant: 'CubiBook AI',
        model,
        reply: safeReply,
        extraction: extractServerSideIntent(cleanMessage, serverTimeSV.dateISO),
        error: null,
      },
      200,
      corsHeaders
    );
  } catch (err) {
    clearTimeout(timeoutId);
    const geminiDurationMs = Date.now() - geminiStartMs;
    const isAbort =
      err instanceof Error &&
      (err.name === 'AbortError' || err.message.toLowerCase().includes('abort'));

    if (isAbort) {
      logSafeDiagnostic(
        'gemini_call_error',
        requestId,
        {
          model,
          reason: 'timeout_abort',
          timeoutMs: GEMINI_TIMEOUT_MS,
          geminiDurationMs,
          totalDurationMs: Date.now() - requestStartMs,
        },
        'error'
      );
      logSafeDiagnostic(
        'request_end',
        requestId,
        {
          status: 504,
          code: 'ai_timeout',
          geminiDurationMs,
          totalDurationMs: Date.now() - requestStartMs,
        },
        'error'
      );
      return jsonResponse(
        {
          success: false,
          code: 'ai_timeout',
          error: AI_UNAVAILABLE_MESSAGE,
        },
        504,
        corsHeaders
      );
    }

    logSafeDiagnostic(
      'gemini_call_error',
      requestId,
      {
        model,
        reason: 'network_or_connection_error',
        geminiDurationMs,
        totalDurationMs: Date.now() - requestStartMs,
      },
      'error'
    );
    logSafeDiagnostic(
      'request_end',
      requestId,
      {
        status: 503,
        code: 'ai_connection_error',
        geminiDurationMs,
        totalDurationMs: Date.now() - requestStartMs,
      },
      'error'
    );
    return jsonResponse(
      {
        success: false,
        code: 'ai_connection_error',
        error: AI_UNAVAILABLE_MESSAGE,
      },
      503,
      corsHeaders
    );
  }
});
