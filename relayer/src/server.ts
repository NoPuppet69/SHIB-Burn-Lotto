/**
 * Gasless entry relayer.
 *
 * POST /enter  { request: { player, tickets, nonce, deadline }, signature }
 *   -> simulates BurnLotto.enterFor, then submits it, paying gas from RELAYER_PRIVATE_KEY.
 * GET  /nonce/:player -> current EIP-712 nonce for that player
 * GET  /health
 *
 * The player still needs a one-time token approval (SHIB has no permit), which they pay
 * for themselves. After that, entries cost them no gas.
 */
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { getAddress, isAddress, isHex, type Address, type Hex } from "viem";
import { BurnLottoAbi } from "./abi/index.js";
import { account, env, log, publicClient, walletClient } from "./config.js";

const hits = new Map<string, { n: number; t: number }>();
function rateLimited(ip: string): boolean {
  const now = Date.now();
  const h = hits.get(ip);
  if (!h || now - h.t > 60_000) {
    hits.set(ip, { n: 1, t: now });
    return false;
  }
  h.n++;
  return h.n > env.rateLimitPerMinute;
}

function send(res: ServerResponse, status: number, body: unknown, origin?: string) {
  const allow = env.allowedOrigins.includes("*") ? "*" : origin && env.allowedOrigins.includes(origin) ? origin : "";
  res.writeHead(status, {
    "content-type": "application/json",
    "access-control-allow-origin": allow,
    "access-control-allow-methods": "GET,POST,OPTIONS",
    "access-control-allow-headers": "content-type",
  });
  res.end(JSON.stringify(body, (_, v) => (typeof v === "bigint" ? v.toString() : v)));
}

async function readJson(req: IncomingMessage): Promise<any> {
  let data = "";
  for await (const chunk of req) {
    data += chunk;
    if (data.length > 10_000) throw new Error("body too large");
  }
  return JSON.parse(data || "{}");
}

async function handleEnter(body: any) {
  const r = body?.request;
  const signature = body?.signature as Hex;
  if (!r || !isAddress(r.player) || !isHex(signature)) throw new Error("bad request");
  const request = {
    player: getAddress(r.player) as Address,
    tickets: BigInt(r.tickets),
    nonce: BigInt(r.nonce),
    deadline: BigInt(r.deadline),
  };
  if (request.tickets <= 0n || request.tickets > env.maxTicketsPerRequest) throw new Error("ticket count not allowed");

  // Simulation catches bad signatures, replays, missing allowance, closed rounds, etc.
  const { request: tx } = await publicClient.simulateContract({
    account,
    address: env.lotto,
    abi: BurnLottoAbi,
    functionName: "enterFor",
    args: [request, signature],
  });
  const hash = await walletClient.writeContract(tx);
  log("enterFor submitted", request.player, request.tickets.toString(), hash);
  return { hash };
}

createServer(async (req, res) => {
  const origin = req.headers.origin;
  const ip = (req.headers["x-forwarded-for"] as string)?.split(",")[0] ?? req.socket.remoteAddress ?? "?";
  try {
    if (req.method === "OPTIONS") return send(res, 204, {}, origin);
    const url = new URL(req.url ?? "/", "http://x");
    if (req.method === "GET" && url.pathname === "/health") {
      const bal = await publicClient.getBalance({ address: account.address });
      return send(res, 200, { ok: true, relayer: account.address, balance: bal, chainId: env.chainId }, origin);
    }
    if (req.method === "GET" && url.pathname.startsWith("/nonce/")) {
      const player = url.pathname.split("/")[2];
      if (!isAddress(player)) return send(res, 400, { error: "bad address" }, origin);
      const nonce = await publicClient.readContract({
        address: env.lotto,
        abi: BurnLottoAbi,
        functionName: "nonces",
        args: [getAddress(player)],
      });
      return send(res, 200, { nonce }, origin);
    }
    if (req.method === "POST" && url.pathname === "/enter") {
      if (rateLimited(ip)) return send(res, 429, { error: "rate limited" }, origin);
      const out = await handleEnter(await readJson(req));
      return send(res, 200, out, origin);
    }
    send(res, 404, { error: "not found" }, origin);
  } catch (e: any) {
    log("error", e?.shortMessage ?? e?.message);
    send(res, 400, { error: e?.shortMessage ?? e?.message ?? "error" }, origin);
  }
}).listen(env.port, () => log(`relayer listening on :${env.port} as ${account.address}`));
