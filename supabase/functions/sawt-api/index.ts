// @ts-nocheck
// SAWT trusted API — Supabase Edge Function (Deno)
const ENCODER = new TextEncoder();
const FIREBASE_JWKS_URL = 'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
let jwksCache = null;
let jwksExpiresAt = 0;
let googleAccessToken = null;
let googleAccessTokenExpiresAt = 0;

Deno.serve(async (request: Request) => {
  // The Firebase service-account secret is stored as the full JSON file.
  // Support both names so an older secret does not break deployment.
  const firebaseServiceAccount =
    Deno.env.get('FIREBASE_SERVICE_ACCOUNT_JSON') ||
    Deno.env.get('FIREBASE_SERVICE_ACCOUNT') || '';

  const env = {
    // Prefer an explicit project-id secret, otherwise read project_id from
    // the service-account JSON. The project ID is not a private credential.
    FIREBASE_PROJECT_ID:
      Deno.env.get('FIREBASE_PROJECT_ID') || serviceAccountProjectId(firebaseServiceAccount),
    FIREBASE_SERVICE_ACCOUNT: firebaseServiceAccount,
    LIVEKIT_API_KEY: Deno.env.get('LIVEKIT_API_KEY') || '',
    LIVEKIT_API_SECRET: Deno.env.get('LIVEKIT_API_SECRET') || '',
    LIVEKIT_URL: Deno.env.get('LIVEKIT_URL') || '',
  };
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: corsHeaders() });
  const url = new URL(request.url);
  const action = url.pathname.split('/').filter(Boolean).pop() || '';
  if (request.method === 'GET' && (action === 'sawt-api' || action === '')) {
    return json({ service: 'SAWT API', status: 'ok', version: '0.1.4', provider: 'Supabase Edge Functions' });
  }
  if (request.method !== 'POST') return json({ error: 'استخدم POST لهذا المسار.' }, 405);
  try {
    const user = await authenticate(request, env);
    let body;
    try {
      body = await request.json();
    } catch (_) {
      throw httpError('محتوى الطلب يجب أن يكون JSON صالحاً.', 400);
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      throw httpError('صيغة بيانات الطلب غير صالحة.', 400);
    }
    if (action === 'token') return await issueRoomToken(user, body, env);
    if (action === 'ensure-trial-room') return await ensureTrialRoom(user, env);
    if (action === 'purchase-room') return await purchaseRoom(user, body, env);
    if (action === 'approve-speaker') return await approveSpeaker(user, body, env);
    if (action === 'release-speaker') return await releaseSpeaker(user, body, env);
    return json({ error: 'المسار غير موجود.' }, 404);
  } catch (error) {
    return json({ error: error?.message || 'حدث خطأ غير متوقع.' }, Number(error?.status || 500));
  }
});

async function authenticate(request, env) {
  const header = request.headers.get('Authorization') || '';
  if (!header.startsWith('Bearer ')) throw httpError('يجب تسجيل الدخول أولاً.', 401);
  const token = header.slice(7).trim();
  const parts = token.split('.');
  if (parts.length !== 3) throw httpError('رمز الدخول غير صالح.', 401);

  let jwtHeader;
  let payload;
  try {
    jwtHeader = decodeJson(parts[0]);
    payload = decodeJson(parts[1]);
  } catch (_) {
    throw httpError('صيغة رمز الدخول غير صالحة.', 401);
  }

  if (jwtHeader.alg !== 'RS256' || !jwtHeader.kid || (jwtHeader.typ && jwtHeader.typ !== 'JWT')) {
    throw httpError('نوع رمز الدخول غير مدعوم.', 401);
  }
  const projectId = env.FIREBASE_PROJECT_ID;
  if (!projectId) throw httpError('إعداد FIREBASE_PROJECT_ID مفقود في خادم SAWT.', 500);

  const now = Math.floor(Date.now() / 1000);
  const validClaims =
    payload.aud === projectId &&
    payload.iss === `https://securetoken.google.com/${projectId}` &&
    typeof payload.sub === 'string' && payload.sub.length > 0 && payload.sub.length <= 128 &&
    Number.isFinite(payload.exp) && payload.exp > now &&
    Number.isFinite(payload.iat) && payload.iat <= now + 60 && payload.iat >= payload.auth_time &&
    Number.isFinite(payload.auth_time) && payload.auth_time > 0 && payload.auth_time <= now + 60 &&
    (payload.nbf === undefined || (Number.isFinite(payload.nbf) && payload.nbf <= now + 60));
  if (!validClaims) throw httpError('انتهت جلسة الدخول أو أنها غير صالحة.', 401);
  const jwks = await getFirebaseJwks();
  const jwk = jwks.keys.find((key) => key.kid === jwtHeader.kid && key.kty === 'RSA');
  if (!jwk) throw httpError('تعذر التحقق من هوية المستخدم.', 401);
  const publicKey = await crypto.subtle.importKey(
    'jwk', jwk,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false, ['verify'],
  );
  const valid = await crypto.subtle.verify(
    'RSASSA-PKCS1-v1_5', publicKey, decodeBase64Url(parts[2]), ENCODER.encode(`${parts[0]}.${parts[1]}`),
  );
  if (!valid) throw httpError('تعذر التحقق من جلسة المستخدم.', 401);
  return { uid: payload.sub, name: payload.name || payload.email || 'مستخدم صَوْت' };
}

async function getFirebaseJwks() {
  if (jwksCache && jwksExpiresAt > Date.now()) return jwksCache;
  const response = await fetch(FIREBASE_JWKS_URL, { headers: { Accept: 'application/json' } });
  if (!response.ok) throw httpError('تعذر جلب مفاتيح التحقق من Firebase.', 502);
  const data = await response.json();
  if (!Array.isArray(data.keys) || data.keys.length === 0) {
    throw httpError('استجابة مفاتيح التحقق من Firebase غير صالحة.', 502);
  }
  jwksCache = data;
  // Respect Google's advertised cache lifetime; use one hour only as a fallback.
  const cacheControl = response.headers.get('cache-control') || '';
  const maxAgeMatch = cacheControl.match(/max-age=(\d+)/i);
  const maxAgeSeconds = maxAgeMatch ? Number(maxAgeMatch[1]) : 3600;
  const safeTtlSeconds = Math.min(12 * 60 * 60, Math.max(60, maxAgeSeconds));
  jwksExpiresAt = Date.now() + safeTtlSeconds * 1000;
  return jwksCache;
}

async function issueRoomToken(user, body, env) {
  requireLiveKit(env);
  const roomId = cleanId(body.roomId);
  const room = await getDocument(`rooms/${roomId}`, env);
  if (!room || room.isActive === false) throw httpError('الغرفة غير موجودة أو مغلقة.', 404);
  const speakers = Array.isArray(room.speakerUids) ? room.speakerUids : [];
  const canPublish = speakers.includes(user.uid);
  if (speakers.length > 5) throw httpError('تجاوزت الغرفة عدد مقاعد المتحدثين المسموح.', 409);
  const participants = await listLiveKitParticipants(roomId, env);
  const activeOthers = participants.filter((participant) => String(participant.identity || '') !== user.uid);
  if (!canPublish) {
    const activeListeners = activeOthers.filter((participant) => !speakers.includes(String(participant.identity || ''))).length;
    if (activeListeners >= 90) throw httpError('اكتمل عدد المستمعين في هذه الغرفة (90 مستمعاً).', 409);
  }
  const now = Math.floor(Date.now() / 1000);
  const token = await signLiveKitToken({
    apiKey: env.LIVEKIT_API_KEY,
    apiSecret: env.LIVEKIT_API_SECRET,
    uid: user.uid,
    name: user.name,
    room: roomId,
    canPublish,
    now,
  });
  return json({ token, url: env.LIVEKIT_URL, role: canPublish ? 'speaker' : 'listener' });
}

// Creates (once) a shared free room for real LiveKit testing.
// The room is created by the trusted service account, never by the mobile client.
// The first authenticated user becomes the owner/speaker; all other users join as listeners.
async function ensureTrialRoom(user, env) {
  requireLiveKit(env);
  const roomId = 'founder-trial';
  const existing = await getDocumentWithMeta(`rooms/${roomId}`, env);
  if (existing) {
    if (existing.data.isTrial !== true || existing.data.isActive !== true) {
      throw httpError('معرّف غرفة التجربة مستخدم لغرفة أخرى. يلزم فحص Firestore قبل المتابعة.', 409);
    }
    return json({ ok: true, roomId, created: false, ownerUid: existing.data.ownerUid || '' });
  }

  const now = new Date().toISOString();
  const root = firestoreRoot(env);
  const fields = {
    name: stringValue('غرفة المؤسس التجريبية'),
    description: stringValue('غرفة صوتية مجانية لاختبار البث المباشر في صَوْت'),
    ownerUid: stringValue(user.uid),
    ownerName: stringValue(user.name || 'مؤسس صَوْت'),
    backgroundId: stringValue('nebula'),
    speakerUids: arrayValue([user.uid]),
    adminUids: arrayValue([]),
    maxSpeakers: intValue(5),
    maxListeners: intValue(90),
    isActive: boolValue(true),
    isTrial: boolValue(true),
    createdAt: timestampValue(now),
    updatedAt: timestampValue(now),
  };

  try {
    await commitWrites(env, [{
      update: { name: `${root}/rooms/${roomId}`, fields },
      currentDocument: { exists: false },
    }]);
    return json({ ok: true, roomId, created: true, ownerUid: user.uid });
  } catch (error) {
    // Handle two devices opening the app at the same time: accept the first
    // successful create only if it created the expected trial room.
    const raced = await getDocument(`rooms/${roomId}`, env).catch(() => null);
    if (raced && raced.isTrial === true && raced.isActive === true) {
      return json({ ok: true, roomId, created: false, ownerUid: raced.ownerUid || '' });
    }
    throw error;
  }
}

async function purchaseRoom(user, body, env) {
  const name = String(body.name || '').trim();
  const description = String(body.description || '').trim().slice(0, 120);
  const allowedBackgrounds = ['nebula', 'royal', 'ocean', 'forest', 'cyber', 'desert'];
  const backgroundId = allowedBackgrounds.includes(body.backgroundId) ? body.backgroundId : 'nebula';
  if (name.length < 3 || name.length > 32) throw httpError('اسم الغرفة يجب أن يكون بين 3 و32 حرفاً.', 400);

  const profileDoc = await getDocumentWithMeta(`profiles/${user.uid}`, env);
  if (!profileDoc) throw httpError('لم يكتمل ملفك الشخصي. أغلق التطبيق وافتحه مجدداً.', 409);
  const balance = Number(profileDoc.data.sawBalance || 0);
  if (balance < 7000) throw httpError(`رصيدك ${balance.toLocaleString('en-US')} SAW. تحتاج 7,000 SAW لشراء غرفة.`, 402);

  const roomId = crypto.randomUUID().replaceAll('-', '').slice(0, 20);
  const transactionId = crypto.randomUUID().replaceAll('-', '');
  const now = new Date().toISOString();
  const ownedRoomIds = Array.isArray(profileDoc.data.ownedRoomIds) ? profileDoc.data.ownedRoomIds : [];
  const root = firestoreRoot(env);
  await commitWrites(env, [
    {
      update: { name: `${root}/profiles/${user.uid}`, fields: {
        sawBalance: intValue(balance - 7000),
        ownedRoomIds: arrayValue([...ownedRoomIds, roomId]),
        updatedAt: timestampValue(now),
      } },
      updateMask: { fieldPaths: ['sawBalance', 'ownedRoomIds', 'updatedAt'] },
      currentDocument: { updateTime: profileDoc.updateTime },
    },
    {
      update: { name: `${root}/rooms/${roomId}`, fields: {
        name: stringValue(name),
        description: stringValue(description || 'مساحة تجمعنا بالصوت'),
        ownerUid: stringValue(user.uid),
        ownerName: stringValue(user.name),
        backgroundId: stringValue(backgroundId),
        speakerUids: arrayValue([user.uid]),
        adminUids: arrayValue([]),
        maxSpeakers: intValue(5),
        maxListeners: intValue(90),
        isActive: boolValue(true),
        createdAt: timestampValue(now),
      } },
      currentDocument: { exists: false },
    },
    {
      update: { name: `${root}/profiles/${user.uid}/transactions/${transactionId}`, fields: {
        type: stringValue('room_purchase'),
        amount: intValue(-7000),
        currency: stringValue('SAW'),
        roomId: stringValue(roomId),
        createdAt: timestampValue(now),
      } },
      currentDocument: { exists: false },
    },
  ]);
  return json({ ok: true, roomId, balance: balance - 7000 });
}

async function approveSpeaker(user, body, env) {
  const roomId = cleanId(body.roomId);
  const targetUid = cleanId(body.targetUid);
  const roomDoc = await getDocumentWithMeta(`rooms/${roomId}`, env);
  if (!roomDoc) throw httpError('الغرفة غير موجودة.', 404);
  const room = roomDoc.data;
  const admins = Array.isArray(room.adminUids) ? room.adminUids : [];
  if (room.ownerUid !== user.uid && !admins.includes(user.uid)) throw httpError('هذه الصلاحية لمالك الغرفة ومشرفيها فقط.', 403);
  const speakers = Array.isArray(room.speakerUids) ? room.speakerUids : [];
  if (speakers.includes(targetUid)) return json({ ok: true, message: 'المستخدم متحدث بالفعل.' });
  if (speakers.length >= 5) throw httpError('اكتملت المقاعد الخمسة للمتحدثين.', 409);
  const requestDoc = await getDocumentWithMeta(`rooms/${roomId}/requests/${targetUid}`, env);
  if (!requestDoc || requestDoc.data.status !== 'pending') throw httpError('طلب التحدث غير موجود أو تمت معالجته.', 404);
  const root = firestoreRoot(env);
  await commitWrites(env, [
    {
      update: { name: `${root}/rooms/${roomId}`, fields: { speakerUids: arrayValue([...speakers, targetUid]) } },
      updateMask: { fieldPaths: ['speakerUids'] },
      currentDocument: { updateTime: roomDoc.updateTime },
    },
    {
      update: { name: `${root}/rooms/${roomId}/requests/${targetUid}`, fields: { status: stringValue('approved'), handledAt: timestampValue(new Date().toISOString()) } },
      updateMask: { fieldPaths: ['status', 'handledAt'] },
      currentDocument: { updateTime: requestDoc.updateTime },
    },
  ]);
  return json({ ok: true });
}

async function releaseSpeaker(user, body, env) {
  const roomId = cleanId(body.roomId);
  const roomDoc = await getDocumentWithMeta(`rooms/${roomId}`, env);
  if (!roomDoc) throw httpError('الغرفة غير موجودة.', 404);
  const room = roomDoc.data;
  if (room.ownerUid === user.uid) return json({ ok: true, ownerSeatReserved: true });
  const speakers = Array.isArray(room.speakerUids) ? room.speakerUids : [];
  if (!speakers.includes(user.uid)) return json({ ok: true, released: false });
  const nextSpeakers = speakers.filter((uid) => uid !== user.uid);
  const root = firestoreRoot(env);
  await commitWrites(env, [{
    update: { name: `${root}/rooms/${roomId}`, fields: { speakerUids: arrayValue(nextSpeakers) } },
    updateMask: { fieldPaths: ['speakerUids'] },
    currentDocument: { updateTime: roomDoc.updateTime },
  }]);
  return json({ ok: true, released: true });
}

async function signLiveKitToken({ apiKey, apiSecret, uid, name, room, canPublish, now }) {
  const header = base64url(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload = base64url(JSON.stringify({
    iss: apiKey,
    sub: uid,
    name: String(name).slice(0, 64),
    nbf: now - 5,
    iat: now,
    exp: now + 900,
    // Listener tokens must not be able to publish audio tracks or LiveKit data.
    // SAWT chat is stored separately in Firestore.
    video: { roomJoin: true, room, canPublish, canSubscribe: true, canPublishData: canPublish },
    roomConfig: { maxParticipants: 95 },
  }));
  const unsigned = `${header}.${payload}`;
  const key = await crypto.subtle.importKey('raw', ENCODER.encode(apiSecret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const signature = await crypto.subtle.sign('HMAC', key, ENCODER.encode(unsigned));
  return `${unsigned}.${base64urlBytes(new Uint8Array(signature))}`;
}


async function listLiveKitParticipants(room, env) {
  const now = Math.floor(Date.now() / 1000);
  const adminToken = await signLiveKitAdminToken({
    apiKey: env.LIVEKIT_API_KEY,
    apiSecret: env.LIVEKIT_API_SECRET,
    room,
    now,
  });
  const host = String(env.LIVEKIT_URL).trim().replace(/^wss:/i, 'https:').replace(/^ws:/i, 'http:').replace(/\/+$/, '');
  const response = await fetch(`${host}/twirp/livekit.RoomService/ListParticipants`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${adminToken}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ room }),
  });
  if (response.status === 404) return [];
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw httpError(`تعذر التحقق من سعة الغرفة في LiveKit (${response.status}).`, 502);
  return Array.isArray(data.participants) ? data.participants : [];
}

async function signLiveKitAdminToken({ apiKey, apiSecret, room, now }) {
  const header = base64url(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload = base64url(JSON.stringify({
    iss: apiKey,
    sub: 'sawt-backend',
    name: 'SAWT API',
    nbf: now - 5,
    iat: now,
    exp: now + 60,
    video: { roomAdmin: true, roomList: true, room },
  }));
  const unsigned = `${header}.${payload}`;
  const key = await crypto.subtle.importKey('raw', ENCODER.encode(apiSecret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const signature = await crypto.subtle.sign('HMAC', key, ENCODER.encode(unsigned));
  return `${unsigned}.${base64urlBytes(new Uint8Array(signature))}`;
}

async function getDocument(path, env) {
  const doc = await getDocumentWithMeta(path, env);
  return doc?.data || null;
}
async function getDocumentWithMeta(path, env) {
  const token = await getGoogleAccessToken(env);
  const response = await fetch(`${firestoreRoot(env)}/${path}`, { headers: { Authorization: `Bearer ${token}` } });
  if (response.status === 404) return null;
  if (!response.ok) throw httpError(`تعذر قراءة Firestore (${response.status}).`, 502);
  const document = await response.json();
  return { data: decodeFields(document.fields || {}), updateTime: document.updateTime };
}
async function commitWrites(env, writes) {
  const token = await getGoogleAccessToken(env);
  const response = await fetch(`${firestoreRoot(env)}:commit`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ writes }),
  });
  if (!response.ok) {
    if (response.status === 409 || response.status === 412) throw httpError('تغير الرصيد أثناء العملية. حدّث الصفحة وحاول مجدداً.', 409);
    const detail = await response.text();
    throw httpError(`تعذر حفظ العملية في Firestore (${response.status}): ${detail.slice(0, 160)}`, 502);
  }
  return response.json();
}

async function getGoogleAccessToken(env) {
  if (googleAccessToken && googleAccessTokenExpiresAt > Date.now() + 60_000) return googleAccessToken;
  if (!env.FIREBASE_SERVICE_ACCOUNT) {
    throw httpError('أضف سر Firebase باسم FIREBASE_SERVICE_ACCOUNT_JSON في Supabase.', 500);
  }

  let account;
  try {
    account = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT);
  } catch (_) {
    throw httpError('محتوى FIREBASE_SERVICE_ACCOUNT_JSON ليس ملف JSON صالحاً.', 500);
  }
  if (!account.client_email || !account.private_key || !account.private_key_id) {
    throw httpError('ملف Firebase Service Account لا يحتوي الحقول المطلوبة.', 500);
  }
  if (account.project_id && env.FIREBASE_PROJECT_ID && account.project_id !== env.FIREBASE_PROJECT_ID) {
    throw httpError('معرّف مشروع Firebase لا يطابق ملف Service Account.', 500);
  }

  const privateKey = await crypto.subtle.importKey(
    'pkcs8', pemToArrayBuffer(String(account.private_key).replaceAll('\\n', '\n')),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'],
  );
  const now = Math.floor(Date.now() / 1000);
  const header = base64url(JSON.stringify({ alg: 'RS256', typ: 'JWT', kid: account.private_key_id }));
  const payload = base64url(JSON.stringify({
    iss: account.client_email,
    scope: 'https://www.googleapis.com/auth/datastore',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  }));
  const unsigned = `${header}.${payload}`;
  const signature = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', privateKey, ENCODER.encode(unsigned));
  const assertion = `${unsigned}.${base64urlBytes(new Uint8Array(signature))}`;
  const response = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }),
  });
  const data = await response.json();
  if (!response.ok || !data.access_token) throw httpError('تعذر الحصول على صلاحية الوصول إلى Firestore.', 502);
  googleAccessToken = data.access_token;
  googleAccessTokenExpiresAt = Date.now() + Number(data.expires_in || 3600) * 1000;
  return googleAccessToken;
}

function decodeFields(fields) { const out = {}; for (const [key, value] of Object.entries(fields)) out[key] = decodeValue(value); return out; }
function decodeValue(value) {
  if ('stringValue' in value) return value.stringValue;
  if ('integerValue' in value) return Number(value.integerValue);
  if ('doubleValue' in value) return Number(value.doubleValue);
  if ('booleanValue' in value) return value.booleanValue;
  if ('timestampValue' in value) return value.timestampValue;
  if ('arrayValue' in value) return (value.arrayValue.values || []).map(decodeValue);
  if ('mapValue' in value) return decodeFields(value.mapValue.fields || {});
  return null;
}
function stringValue(value) { return { stringValue: String(value) }; }
function intValue(value) { return { integerValue: String(Math.trunc(value)) }; }
function boolValue(value) { return { booleanValue: Boolean(value) }; }
function timestampValue(value) { return { timestampValue: value }; }
function arrayValue(values) { return { arrayValue: { values: values.map(stringValue) } }; }
function firestoreRoot(env) {
  if (!env.FIREBASE_PROJECT_ID) {
    throw httpError('تعذر تحديد Firebase Project ID. أضف FIREBASE_PROJECT_ID أو تحقق من ملف Service Account JSON.', 500);
  }
  return `https://firestore.googleapis.com/v1/projects/${env.FIREBASE_PROJECT_ID}/databases/(default)/documents`;
}
function serviceAccountProjectId(rawJson) {
  if (!rawJson) return '';
  try {
    const account = JSON.parse(rawJson);
    return typeof account.project_id === 'string' ? account.project_id.trim() : '';
  } catch (_) {
    return '';
  }
}
function requireLiveKit(env) {
  if (!env.LIVEKIT_API_KEY || !env.LIVEKIT_API_SECRET || !env.LIVEKIT_URL) throw httpError('إعدادات LiveKit غير مكتملة في خادم SAWT.', 500);
}
function cleanId(value) {
  const id = String(value || '').trim();
  if (!/^[A-Za-z0-9_-]{4,128}$/.test(id)) throw httpError('معرّف الغرفة أو المستخدم غير صالح.', 400);
  return id;
}
function decodeJson(part) { return JSON.parse(new TextDecoder().decode(decodeBase64Url(part))); }
function base64url(text) { return base64urlBytes(ENCODER.encode(text)); }
function base64urlBytes(bytes) {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/g, '');
}
function decodeBase64Url(text) {
  const base64 = text.replaceAll('-', '+').replaceAll('_', '/') + '='.repeat((4 - text.length % 4) % 4);
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}
function pemToArrayBuffer(pem) {
  const base64 = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, '');
  return decodeBase64Url(base64.replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/g, ''));
}
function httpError(message, status) { const error = new Error(message); error.status = status; return error; }
function corsHeaders() {
  return {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type, apikey, x-client-info',
    'Content-Type': 'application/json; charset=utf-8',
  };
}
function json(data, status = 200) { return new Response(JSON.stringify(data), { status, headers: corsHeaders() }); }
