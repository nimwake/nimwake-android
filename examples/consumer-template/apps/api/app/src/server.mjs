// Node 서버 앱의 예시 — 메모를 저장하는 작은 API. 폰에서 지킬 것 넷을 보인다:
//   1. PORT · HOSTNAME으로 듣는다        gateway만 닿게 (manifest의 [runtime.env])
//   2. NIMWAKE_DATA_DIR에 저장한다       작업 디렉터리는 배포마다 바뀐다
//   3. NIMWAKE_SECRETS_DIR에서 비밀을    make secret APP=api KEY=API_TOKEN < 파일
//   4. SIGTERM이면 하던 요청을 마친다     Core가 유휴 앱을 내릴 때 · 배포할 때 온다
import { createHash, timingSafeEqual } from "node:crypto";
import { mkdirSync, readFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";

const port = Number(process.env.PORT ?? 3000);
const hostname = process.env.HOSTNAME ?? "127.0.0.1";
const maxBody = 64 * 1024;

// 개발 머신에서는 배포가 채우는 변수가 없다 — ./.data에 둔다
const dataDir = process.env.NIMWAKE_DATA_DIR ?? ".data";
mkdirSync(dataDir, { recursive: true });
const db = new DatabaseSync(join(dataDir, "notes.db"));
db.exec("PRAGMA journal_mode = WAL");
db.exec("CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY, text TEXT NOT NULL, created_at TEXT NOT NULL)");

// 비밀은 키마다 파일 하나. 시작할 때 읽는다 — 바꾼 값은 앱이 다시 뜰 때 들어온다
function secret(key) {
  const dir = process.env.NIMWAKE_SECRETS_DIR;
  if (!dir) return process.env[key] ?? "";
  try {
    return readFileSync(join(dir, key), "utf8").trim();
  } catch (error) {
    if (error.code === "ENOENT") return "";
    throw error;
  }
}
const token = secret("API_TOKEN");

const digest = (value) => createHash("sha256").update(value).digest();
const authorized = (req) =>
  timingSafeEqual(digest(req.headers.authorization ?? ""), digest(`Bearer ${token}`));

function send(res, status, body) {
  res.writeHead(status, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" });
  res.end(JSON.stringify(body));
}

async function readJson(req) {
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > maxBody) throw Object.assign(new Error("body too large"), { status: 413 });
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw Object.assign(new Error("body is not JSON"), { status: 400 });
  }
}

async function handle(req, res) {
  const { pathname } = new URL(req.url, "http://localhost");
  if (pathname === "/" && req.method === "GET") {
    return send(res, 200, { ok: true });
  }
  if (pathname !== "/notes") return send(res, 404, { error: "not found" });
  if (req.method !== "GET" && req.method !== "POST") return send(res, 405, { error: "GET or POST" });

  // 토큰을 넣기 전에는 읽기도 쓰기도 열지 않는다
  if (!token) return send(res, 503, { error: "API_TOKEN is not set — make secret APP=<name> KEY=API_TOKEN < file" });
  if (!authorized(req)) return send(res, 401, { error: "Authorization: Bearer <API_TOKEN>" });

  if (req.method === "GET") {
    return send(res, 200, db.prepare("SELECT id, text, created_at FROM notes ORDER BY id DESC LIMIT 100").all());
  }
  const body = await readJson(req);
  if (typeof body?.text !== "string" || body.text === "") return send(res, 400, { error: "text is required" });
  // 저장한 뒤에 답한다 — 응답 뒤에 남긴 일은 앱이 잠들면 끊길 수 있다
  const { lastInsertRowid } = db
    .prepare("INSERT INTO notes (text, created_at) VALUES (?, ?)")
    .run(body.text, new Date().toISOString());
  return send(res, 201, { id: Number(lastInsertRowid) });
}

const server = createServer((req, res) => {
  handle(req, res).catch((error) => {
    if (!error.status) console.error(error);
    if (res.headersSent) return res.destroy();
    send(res, error.status ?? 500, { error: error.status ? error.message : "internal error" });
  });
});

server.listen(port, hostname, () => console.log(`listening on http://${hostname}:${port}`));

// 새 연결을 받지 않고, 하던 요청이 끝나면 DB를 닫고 끝난다. 쉬는 keep-alive 연결은 close()가 닫는다
let stopping = false;
for (const signal of ["SIGTERM", "SIGINT"]) {
  process.on(signal, () => {
    if (stopping) return;
    stopping = true;
    server.close(() => {
      db.close();
      process.exit(0);
    });
  });
}
