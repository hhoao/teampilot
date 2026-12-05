// Generated from adapter/doubao-acp.mjs. Do not edit by hand.
const doubaoAcpScript = r'''#!/usr/bin/env node
// Doubao CLI does not speak ACP. This process is the stdio JSON-RPC adapter:
// one `doubao -p --output-format stream-json` child per prompt.

import { spawn as nodeSpawn } from 'node:child_process';
import { appendFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import readline from 'node:readline';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const CLI_MODES = ['ask_risky', 'ask_always', 'always_allow'];
const CLI_MODE_SET = new Set(CLI_MODES);
const EFFORT_LEVELS = ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'];
const EFFORT_SET = new Set(EFFORT_LEVELS);
const PROBE_TIMEOUT_MS = 8000;

const MODE_INFO = [
  { id: 'ask_risky', name: 'Ask risky', description: 'Ask before risky tool calls' },
  { id: 'ask_always', name: 'Ask always', description: 'Ask before every tool call' },
  { id: 'always_allow', name: 'Always allow', description: 'Run tools without asking' },
];

// `doubao --service-start` exits 0 after launching the background service.
// A second start exits non-zero and says the service is already running.
// Both mean headless `doubao -p` can connect.
export function sharedServiceReady(code, output) {
  if (code === 0) return true;
  const text = String(output ?? '');
  const lower = text.toLowerCase();
  return (
    text.includes('已在运行') ||
    text.includes('正在启动') ||
    lower.includes('already running') ||
    lower.includes('already started') ||
    lower.includes('is running')
  );
}

export function permissionModeFromApproval(raw) {
  const value = String(raw ?? '').trim();
  if (CLI_MODE_SET.has(value)) return value;
  if (value === 'full_access' || value === 'never' || value === 'autoApprove') {
    return 'always_allow';
  }
  return 'ask_risky';
}

export function permissionModeFromEnv(env = {}) {
  const explicit = String(env.DOUBAO_PERMISSION_MODE ?? '').trim();
  if (CLI_MODE_SET.has(explicit)) return explicit;
  return permissionModeFromApproval(env.TEAMILOT_ACP_APPROVAL || explicit);
}

export function toolKind(name) {
  const segments = String(name ?? '')
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .filter(Boolean);
  const has = (words) => segments.some((segment) => words.includes(segment));
  if (has(['bash', 'shell', 'command', 'exec', 'terminal'])) return 'execute';
  if (has(['read', 'cat', 'view'])) return 'read';
  if (has(['grep', 'glob', 'search', 'find', 'rg'])) return 'search';
  if (has(['write', 'edit', 'patch', 'replace'])) return 'edit';
  if (has(['delete', 'remove', 'unlink'])) return 'delete';
  if (has(['move', 'rename'])) return 'move';
  if (has(['fetch', 'http', 'browse'])) return 'fetch';
  if (has(['think', 'plan'])) return 'think';
  return 'other';
}

export function buildArgv({
  bin = 'doubao',
  cwd,
  prompt,
  permissionMode = 'ask_risky',
  resume = '',
  model = '',
  effort = '',
  cwdExists = existsSync,
}) {
  if (!path.isAbsolute(cwd)) {
    throw Object.assign(new Error('working directory must be absolute'), { code: -32602 });
  }
  if (!cwdExists(cwd)) {
    throw Object.assign(new Error('working directory does not exist'), { code: -32602 });
  }
  const argv = [bin, '-C', cwd];
  if (resume) argv.push('--resume', String(resume));
  argv.push(
    '-p',
    String(prompt ?? ''),
    '--output-format',
    'stream-json',
    '--permission-mode',
    permissionMode,
  );
  if (model) argv.push('--model', String(model));
  if (effort) argv.push('--effort', String(effort));
  return argv;
}

export function parseModelList(payload) {
  const empty = { models: [], defaultModel: '', rememberedEffort: '' };
  let data = payload;
  if (typeof payload === 'string') {
    const trimmed = payload.trim();
    if (!trimmed) return empty;
    try {
      data = JSON.parse(trimmed);
    } catch {
      for (const line of trimmed.split('\n')) {
        const candidate = line.trim();
        if (!candidate.startsWith('{') && !candidate.startsWith('[')) continue;
        try {
          const parsed = parseModelList(JSON.parse(candidate));
          if (parsed.models.length) return parsed;
        } catch {
          // Keep scanning. Log lines are not the model list.
        }
      }
      return empty;
    }
  }
  if (Array.isArray(data)) {
    return { models: data.map(modelRecord).filter(Boolean), defaultModel: '', rememberedEffort: '' };
  }
  if (!data || typeof data !== 'object') return empty;
  if (data.is_error === true) return empty;
  const result = data.result;
  const source =
    result &&
    typeof result === 'object' &&
    !Array.isArray(result) &&
    (result.models != null || result.modelList != null || result.model_list != null)
      ? result
      : data;
  let raw = source.models ?? source.modelList ?? source.model_list ?? [];
  if (raw && !Array.isArray(raw) && Array.isArray(raw.item_list)) raw = raw.item_list;
  if (!Array.isArray(raw)) raw = [];
  return {
    models: raw.map(modelRecord).filter(Boolean),
    defaultModel: defaultModelOf(source, data, raw),
    rememberedEffort: firstText(
      source.rememberedEffort,
      source.remembered_effort,
      data.rememberedEffort,
      data.remembered_effort,
    ),
  };
}

function defaultModelOf(source, data, raw) {
  const named = firstText(
    source.defaultModel,
    source.default_model,
    data.defaultModel,
    data.default_model,
  );
  if (named) return named;
  for (const item of raw) {
    if (!item || typeof item !== 'object' || item.is_default !== true) continue;
    const record = modelRecord(item);
    if (record) return record.value;
  }
  return '';
}

function firstText(...values) {
  for (const value of values) {
    const text = String(value ?? '').trim();
    if (text) return text;
  }
  return '';
}

function modelRecord(item) {
  if (typeof item === 'string') {
    const value = item.trim();
    return value ? { value, name: value } : null;
  }
  if (!item || typeof item !== 'object') return null;
  const value = String(item.value ?? item.id ?? item.model_id ?? item.modelId ?? '').trim();
  if (!value) return null;
  const name = String(
    item.name ?? item.label ?? item.display_name ?? item.displayName ?? value,
  ).trim();
  return { value, name: name || value };
}

export function configOptions({ models = [], currentModel = '', currentEffort = '' } = {}) {
  const options = [];
  const list = models
    .filter((model) => model && model.value)
    .map((model) => ({ value: String(model.value), name: String(model.name || model.value) }));
  const selected = String(currentModel ?? '').trim();
  if (selected && !list.some((model) => model.value === selected)) {
    list.unshift({ value: selected, name: selected });
  }
  if (list.length > 0) {
    options.push({
      type: 'select',
      id: 'model',
      name: 'Model',
      category: 'model',
      currentValue: selected || list[0].value,
      options: list,
    });
  }
  const effort = EFFORT_SET.has(currentEffort) ? currentEffort : 'medium';
  options.push({
    type: 'select',
    id: 'effort',
    name: 'Effort',
    category: 'thought_level',
    currentValue: effort,
    options: EFFORT_LEVELS.map((value) => ({ value, name: value })),
  });
  return options;
}

export async function promptText({ prompt, role = '', resume = '', prompted = false }) {
  const body = String(prompt ?? '');
  const prefix = String(role ?? '').trim();
  if (!prompted && !resume && prefix) {
    return { text: `${prefix}\n\n${body}`, prompted: true };
  }
  return { text: body, prompted: Boolean(prompted || resume) };
}

export function consumeStreamLine(line, state = { sawTextDelta: false }) {
  const sawTextDelta = Boolean(state?.sawTextDelta);
  let parsed;
  try {
    parsed = JSON.parse(line);
  } catch {
    return blank(sawTextDelta);
  }
  if (!parsed || typeof parsed !== 'object') return blank(sawTextDelta);
  const conversationId = firstId(parsed);
  if (parsed.type === 'system' || parsed.type === 'session') {
    return { updates: [], stopReason: null, conversationId, sawTextDelta };
  }
  if (parsed.type === 'stream_event') {
    const event = parsed.event ?? {};
    const delta = event.delta ?? {};
    if (event.type === 'content_block_delta' && delta.type === 'text_delta' && delta.text) {
      return {
        updates: [textChunk(String(delta.text))],
        stopReason: null,
        conversationId: null,
        sawTextDelta: true,
      };
    }
    return blank(sawTextDelta);
  }
  if (parsed.type === 'assistant') {
    return {
      updates: contentUpdates(parsed.message?.content, sawTextDelta),
      stopReason: null,
      conversationId,
      sawTextDelta,
    };
  }
  if (parsed.type === 'user') {
    return {
      updates: toolResults(parsed.message?.content),
      stopReason: null,
      conversationId: null,
      sawTextDelta,
    };
  }
  if (parsed.type === 'result' || parsed.type === 'error') {
    return {
      updates: denialUpdates(parsed.permission_denials),
      stopReason: stopReasonFor(parsed),
      conversationId,
      sawTextDelta,
    };
  }
  return blank(sawTextDelta);
}

export function createStreamMapper() {
  const state = { sawTextDelta: false };
  return {
    push(line) {
      const mapped = consumeStreamLine(line, state);
      state.sawTextDelta = mapped.sawTextDelta;
      return mapped;
    },
  };
}

function blank(sawTextDelta) {
  return { updates: [], stopReason: null, conversationId: null, sawTextDelta };
}

function textChunk(text) {
  return { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text } };
}

function firstId(parsed) {
  const value = parsed.session_id ?? parsed.sessionId ?? parsed.conversation_id ?? '';
  const text = String(value).trim();
  return text || null;
}

function contentUpdates(content, sawTextDelta) {
  if (!Array.isArray(content)) return [];
  const updates = [];
  for (const block of content) {
    if (!block || typeof block !== 'object') continue;
    if (block.type === 'text' && block.text && !sawTextDelta) {
      updates.push(textChunk(String(block.text)));
    }
    if (block.type === 'tool_use') {
      const name = String(block.name ?? 'tool');
      updates.push({
        sessionUpdate: 'tool_call',
        toolCallId: String(block.id ?? ''),
        title: name,
        kind: toolKind(name),
        status: 'in_progress',
        rawInput: block.input ?? {},
      });
    }
  }
  return updates;
}

function toolResults(content) {
  if (!Array.isArray(content)) return [];
  const updates = [];
  for (const block of content) {
    if (!block || block.type !== 'tool_result') continue;
    updates.push({
      sessionUpdate: 'tool_call_update',
      toolCallId: String(block.tool_use_id ?? block.toolUseId ?? ''),
      status: block.is_error ? 'failed' : 'completed',
      rawOutput: outputText(block.content),
    });
  }
  return updates;
}

function outputText(content) {
  if (typeof content === 'string') return content;
  if (Array.isArray(content)) {
    return content
      .map((part) => {
        if (typeof part === 'string') return part;
        if (part && typeof part.text === 'string') return part.text;
        return '';
      })
      .join('');
  }
  if (content == null) return '';
  return typeof content === 'string' ? content : JSON.stringify(content);
}

function denialUpdates(denials) {
  if (!Array.isArray(denials) || denials.length === 0) return [];
  const text = denials
    .map((denial) => {
      const tool = denial?.tool_name || denial?.tool || 'tool';
      const reason = denial?.reason || denial?.message || 'denied';
      return `${tool}: ${reason}`;
    })
    .join('\n');
  return [textChunk(text)];
}

function stopReasonFor(parsed) {
  const subtype = String(parsed.subtype ?? '');
  if (
    parsed.is_error ||
    parsed.type === 'error' ||
    subtype === 'error' ||
    subtype === 'interaction_required'
  ) {
    return 'refusal';
  }
  if (subtype === 'max_tokens') return 'max_tokens';
  if (subtype === 'cancelled' || subtype === 'canceled') return 'cancelled';
  return 'end_turn';
}

function rpcError(code, message) {
  const error = new Error(message);
  error.code = code;
  return error;
}

function promptBody(prompt) {
  if (typeof prompt === 'string') return prompt;
  if (!Array.isArray(prompt)) return '';
  const parts = [];
  for (const block of prompt) {
    if (!block || typeof block !== 'object') continue;
    if (block.type === 'text' && block.text) parts.push(String(block.text));
    else if (block.type === 'resource' && block.resource?.text) parts.push(String(block.resource.text));
    else if (typeof block.text === 'string') parts.push(block.text);
  }
  return parts.join('\n');
}

function sessionView(session) {
  return {
    modes: {
      currentModeId: session.mode,
      availableModes: MODE_INFO,
    },
    configOptions: configOptions({
      models: session.models,
      currentModel: session.model,
      currentEffort: session.effort,
    }),
  };
}

export function createSessionController({
  env = process.env,
  cwdExists = existsSync,
  spawn = defaultSpawn,
} = {}) {
  const sessions = new Map();
  let sequence = 0;
  let currentIo = { respond() {}, notify() {} };
  const bin = () => String(env.DOUBAO_BIN || 'doubao');

  async function ensureSharedService() {
    const child = spawn([bin(), '--service-start'], { timeoutMs: 15000 });
    let stdout = '';
    for await (const line of child.lines()) stdout += `${line}\n`;
    const code = await child.exitCode;
    const stderr = await child.stderr();
    if (sharedServiceReady(code, `${stdout}\n${stderr}`)) return;
    const detail = `${stderr}\n${stdout}`.trim().slice(-800);
    throw rpcError(
      -32603,
      detail
        ? `Doubao shared service did not start: ${detail}`
        : `Doubao shared service did not start (exit ${code})`,
    );
  }

  async function listModels() {
    try {
      await ensureSharedService();
      const child = spawn([bin(), 'model', 'list', '--json'], { timeoutMs: PROBE_TIMEOUT_MS });
      let raw = '';
      for await (const line of child.lines()) raw += `${line}\n`;
      const code = await child.exitCode;
      if (code !== 0) return parseModelList('');
      return parseModelList(raw);
    } catch {
      return parseModelList('');
    }
  }

  function openSession({ id, cwd, resumeId = '' }) {
    const session = {
      id,
      cwd,
      resumeId,
      mode: permissionModeFromEnv(env),
      model: String(env.DOUBAO_MODEL ?? '').trim(),
      effort: EFFORT_SET.has(env.DOUBAO_EFFORT) ? env.DOUBAO_EFFORT : 'medium',
      models: [],
      prompted: false,
      running: false,
      cancelled: false,
      child: null,
    };
    sessions.set(id, session);
    return session;
  }

  async function applyModelList(session) {
    const listed = await listModels();
    session.models = listed.models;
    if (!session.model && listed.defaultModel) session.model = listed.defaultModel;
    if (session.effort === 'medium' && EFFORT_SET.has(listed.rememberedEffort)) {
      session.effort = listed.rememberedEffort;
    }
  }

  return {
    async dispatch(message, io) {
      currentIo = io;
      const hasId = message && Object.prototype.hasOwnProperty.call(message, 'id')
        && message.id !== null
        && message.id !== undefined;
      try {
        const result = await route(message);
        if (hasId && result !== undefined) {
          io.respond({ jsonrpc: '2.0', id: message.id, result });
        }
      } catch (error) {
        if (hasId) {
          io.respond({
            jsonrpc: '2.0',
            id: message.id,
            error: { code: error.code ?? -32603, message: error.message || 'Internal error' },
          });
        }
      }
    },
  };

  async function route(message) {
    const method = message?.method;
    const params = message?.params ?? {};
    if (method === 'initialize') {
      return {
        protocolVersion: 1,
        agentCapabilities: {
          loadSession: true,
          promptCapabilities: { image: false, audio: false, embeddedContext: true },
          mcpCapabilities: { http: false, sse: false },
        },
        authMethods: [
          {
            id: 'doubao-login',
            name: 'Doubao login',
            description: 'Enterprise Doubao account. Run `doubao login` and scan the QR code.',
          },
        ],
        agentInfo: { name: 'Doubao CLI', version: 'doubao-acp' },
      };
    }
    if (method === 'authenticate') {
      if (params.methodId !== 'doubao-login') {
        throw rpcError(-32602, 'Unknown authentication method');
      }
      await ensureSharedService();
      const child = spawn([bin(), 'auth', 'status', '--verify'], { timeoutMs: PROBE_TIMEOUT_MS });
      for await (const line of child.lines()) void line;
      const code = await child.exitCode;
      if (code !== 0) {
        throw rpcError(
          -32000,
          'Doubao is not logged in. Run `doubao login` and scan the enterprise QR code.',
        );
      }
      return {};
    }
    if (method === 'session/new') {
      const cwd = String(params.cwd ?? '');
      buildArgv({
        bin: bin(),
        cwd,
        prompt: '',
        permissionMode: permissionModeFromEnv(env),
        cwdExists,
      });
      const session = openSession({ id: `doubao-${++sequence}`, cwd });
      await applyModelList(session);
      return { sessionId: session.id, ...sessionView(session) };
    }
    if (method === 'session/load') {
      const cwd = String(params.cwd ?? '');
      const sessionId = String(params.sessionId ?? '');
      if (!sessionId) throw rpcError(-32602, 'sessionId is required');
      buildArgv({
        bin: bin(),
        cwd,
        prompt: '',
        permissionMode: permissionModeFromEnv(env),
        cwdExists,
      });
      const session = openSession({ id: sessionId, cwd, resumeId: sessionId });
      await applyModelList(session);
      return sessionView(session);
    }
    if (method === 'session/prompt') return runPrompt(params);
    if (method === 'session/cancel') {
      const session = sessions.get(params.sessionId);
      if (session) {
        session.cancelled = true;
        session.child?.kill();
      }
      return undefined;
    }
    if (method === 'session/set_mode') {
      const session = requireSession(params.sessionId);
      if (!CLI_MODE_SET.has(params.modeId)) throw rpcError(-32602, 'Unknown mode');
      session.mode = params.modeId;
      return {};
    }
    if (method === 'session/set_config_option') {
      const session = requireSession(params.sessionId);
      const value = params.value;
      if (params.configId === 'model' && value) session.model = String(value);
      if (params.configId === 'effort' && EFFORT_SET.has(value)) session.effort = value;
      return { configOptions: sessionView(session).configOptions };
    }
    throw rpcError(-32601, `Method not found: ${method}`);
  }

  function requireSession(sessionId) {
    const session = sessions.get(sessionId);
    if (!session) throw rpcError(-32602, 'Unknown session');
    return session;
  }

  async function runPrompt(params) {
    const sink = currentIo;
    const session = requireSession(params.sessionId);
    if (session.running) throw rpcError(-32002, 'A prompt is already running');
    session.running = true;
    session.cancelled = false;
    const mapper = createStreamMapper();
    let stop = null;
    let assistant = '';
    try {
      let role = '';
      const dir = env.DOUBAO_SESSION_DIR;
      if (dir && !session.prompted && !session.resumeId) {
        try {
          role = await readFile(path.join(dir, 'role.md'), 'utf8');
        } catch {
          role = '';
        }
      }
      if (session.cancelled) return { stopReason: 'cancelled' };
      const composed = await promptText({
        prompt: promptBody(params.prompt),
        role,
        resume: session.resumeId,
        prompted: session.prompted,
      });
      if (session.cancelled) return { stopReason: 'cancelled' };
      session.prompted = composed.prompted;
      const argv = buildArgv({
        bin: bin(),
        cwd: session.cwd,
        prompt: composed.text,
        permissionMode: session.mode,
        resume: session.resumeId,
        model: session.model,
        effort: session.effort,
        cwdExists,
      });
      await appendTranscript(dir, 'user', composed.text);
      if (session.cancelled) return { stopReason: 'cancelled' };
      await ensureSharedService();
      if (session.cancelled) return { stopReason: 'cancelled' };
      const child = spawn(argv, {});
      session.child = child;
      for await (const line of child.lines()) {
        const mapped = mapper.push(line);
        if (mapped.conversationId) {
          session.resumeId = mapped.conversationId;
          await writeConversationId(dir, mapped.conversationId);
        }
        for (const update of mapped.updates) {
          if (update.sessionUpdate === 'agent_message_chunk' && update.content?.text) {
            assistant += update.content.text;
          }
          notify(session.id, update);
        }
        if (mapped.stopReason) stop = mapped.stopReason;
      }
      const code = await child.exitCode;
      if (!stop && session.cancelled) stop = 'cancelled';
      if (!stop && code === 0) stop = 'end_turn';
      if (!stop) {
        const stderr = (await child.stderr()).trim().slice(-800);
        throw rpcError(-32603, `doubao exited ${code}${stderr ? `: ${stderr}` : ''}`);
      }
      await appendTranscript(dir, 'assistant', assistant);
      return { stopReason: stop };
    } finally {
      session.child?.kill();
      session.running = false;
      session.child = null;
    }

    function notify(sessionId, update) {
      sink.notify({
        jsonrpc: '2.0',
        method: 'session/update',
        params: { sessionId, update },
      });
    }
  }
}

const liveChildren = new Set();

function trackChild(child) {
  liveChildren.add(child);
  child.on('close', () => {
    liveChildren.delete(child);
  });
}

function signalChildGroup(child, signal) {
  if (!child?.pid) return;
  try {
    process.kill(-child.pid, signal);
  } catch {
    try {
      child.kill(signal);
    } catch {
      /* already gone */
    }
  }
}

function reapLiveChildren() {
  for (const child of [...liveChildren]) {
    signalChildGroup(child, 'SIGTERM');
    signalChildGroup(child, 'SIGKILL');
  }
}

// Entrypoint only. These handlers stay synchronous: process exit skips async
// finally, and the deferred SIGKILL timer does not run on the way out.
function installChildReaper() {
  const halt = (status) => {
    try {
      reapLiveChildren();
    } finally {
      process.exit(status);
    }
  };
  process.on('SIGTERM', () => halt(143));
  process.on('SIGINT', () => halt(130));
  process.on('SIGHUP', () => halt(129));
  process.on('exit', reapLiveChildren);
}

function defaultSpawn(argv, { timeoutMs } = {}) {
  const child = nodeSpawn(argv[0], argv.slice(1), {
    detached: true,
    stdio: ['ignore', 'pipe', 'pipe'],
    env: process.env,
  });
  trackChild(child);
  const stderr = [];
  child.stderr?.on('data', (chunk) => {
    stderr.push(chunk);
    if (stderr.length > 40) stderr.shift();
  });
  let timer;
  if (timeoutMs) {
    timer = setTimeout(() => killChild(child), timeoutMs);
  }
  const exitCode = new Promise((resolve) => {
    child.on('error', () => resolve(127));
    child.on('close', (code) => {
      if (timer) clearTimeout(timer);
      resolve(code ?? 1);
    });
  });
  return {
    async *lines() {
      if (!child.stdout) return;
      const lines = readline.createInterface({ input: child.stdout, crlfDelay: Infinity });
      for await (const line of lines) yield line;
    },
    stderr: async () => Buffer.concat(stderr).toString('utf8'),
    kill() {
      killChild(child);
    },
    exitCode,
  };
}

function killChild(child) {
  if (!child?.pid) return;
  signalChildGroup(child, 'SIGTERM');
  setTimeout(() => signalChildGroup(child, 'SIGKILL'), 400).unref?.();
}

async function writeConversationId(dir, id) {
  if (!dir || !id) return;
  await mkdir(dir, { recursive: true });
  await writeFile(path.join(dir, 'conversation-id'), id);
}

async function appendTranscript(dir, role, text) {
  if (!dir || !text) return;
  await mkdir(dir, { recursive: true });
  await appendFile(
    path.join(dir, 'doubao-transcript.jsonl'),
    `${JSON.stringify({ role, text })}\n`,
  );
}

export async function main() {
  const controller = createSessionController({ env: process.env });
  const input = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
  const write = (message) => {
    process.stdout.write(`${JSON.stringify(message)}\n`);
  };
  const io = { respond: write, notify: write };
  const prompts = new Set();
  for await (const line of input) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    let message;
    try {
      message = JSON.parse(trimmed);
    } catch {
      write({ jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } });
      continue;
    }
    const pending = controller.dispatch(message, io);
    // A prompt blocks on the child. Keep reading so session/cancel can kill it.
    if (message?.method === 'session/prompt') {
      const tracked = pending.then(
        () => {},
        () => {},
      );
      prompts.add(tracked);
      tracked.finally(() => prompts.delete(tracked));
      continue;
    }
    await pending;
  }
  await Promise.all(prompts);
}

const invoked = process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;
if (invoked) {
  installChildReaper();
  main();
}
''';
