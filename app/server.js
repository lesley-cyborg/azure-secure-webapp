const http = require("http");
const dns = require("dns").promises;
const net = require("net");

const sqlHost = process.env.SQL_FQDN;
const kvUri = (process.env.KV_URI || "").replace(/\/$/, "");
const kvHost = kvUri ? new URL(kvUri).hostname : "";

async function lookup(host) {
  try {
    const r = await dns.lookup(host, { all: true });
    return { host, addresses: r.map((x) => x.address) };
  } catch (e) {
    return { host, error: e.code || e.message };
  }
}

function tcp(host, port, ms = 3000) {
  return new Promise((resolve) => {
    const s = net.connect({ host, port });
    const done = (ok, detail) => {
      s.destroy();
      resolve({ host, port, ok, detail });
    };
    s.setTimeout(ms, () => done(false, "timeout"));
    s.on("connect", () => done(true, "connected"));
    s.on("error", (e) => done(false, e.code || e.message));
  });
}

async function step(name, fn) {
  const t0 = Date.now();
  try {
    const out = await fn();
    return { step: name, ms: Date.now() - t0, ...out };
  } catch (e) {
    return {
      step: name,
      ms: Date.now() - t0,
      error: e.name === "TimeoutError" ? "timeout" : e.message,
      cause: e.cause && (e.cause.code || e.cause.message),
    };
  }
}

async function keyVaultList() {
  let token;
  const t = await step("token", async () => {
    const url =
      `${process.env.IDENTITY_ENDPOINT}?api-version=2019-08-01` +
      `&resource=${encodeURIComponent("https://vault.azure.net")}`;
    const r = await fetch(url, {
      headers: { "X-IDENTITY-HEADER": process.env.IDENTITY_HEADER },
      signal: AbortSignal.timeout(20000),
    });
    if (!r.ok) return { status: r.status };
    token = (await r.json()).access_token;
    return { status: r.status };
  });
  if (!token) return { token: t };

  const v = await step("list-secrets", async () => {
    const r = await fetch(`${kvUri}/secrets?api-version=7.4`, {
      headers: { Authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(20000),
    });
    const body = await r.json().catch(() => ({}));
    return { status: r.status, code: body?.error?.innererror?.code };
  });
  return { token: t, vault: v };
}

http
  .createServer(async (req, res) => {
    if (process.env.ENABLE_DIAG === "true" && req.url === "/diag") {
      const body = {
        dns: await Promise.all([lookup(sqlHost), lookup(kvHost)]),
        tcp: await Promise.all([tcp(sqlHost, 1433), tcp(kvHost, 443)]),
        keyVault: await keyVaultList(),
      };
      res.writeHead(200, { "Content-Type": "application/json" });
      return res.end(JSON.stringify(body, null, 2));
    }
    res.writeHead(200);
    res.end("portal up");
  })
  .listen(process.env.PORT || 8080);