import assert from 'node:assert/strict';
import { chmod, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';

import {
  buildArgv,
  configOptions,
  consumeStreamLine,
  createStreamMapper,
  permissionModeFromEnv,
  promptText,
  parseModelList,
  toolKind,
  createSessionController,
} from '../doubao-acp.mjs';

test('permission mode maps approval aliases and keeps an explicit CLI mode', () => {
  assert.equal(permissionModeFromEnv({}), 'ask_risky');
  assert.equal(permissionModeFromEnv({ TEAMILOT_ACP_APPROVAL: 'ask' }), 'ask_risky');
  assert.equal(
    permissionModeFromEnv({ TEAMILOT_ACP_APPROVAL: 'cliDefault' }),
    'ask_risky',
  );
  assert.equal(
    permissionModeFromEnv({ TEAMILOT_ACP_APPROVAL: 'full_access' }),
    'always_allow',
  );
  assert.equal(
    permissionModeFromEnv({ TEAMILOT_ACP_APPROVAL: 'never' }),
    'always_allow',
  );
  assert.equal(
    permissionModeFromEnv({ TEAMILOT_ACP_APPROVAL: 'autoApprove' }),
    'always_allow',
  );
  assert.equal(
    permissionModeFromEnv({
      DOUBAO_PERMISSION_MODE: 'ask_always',
      TEAMILOT_ACP_APPROVAL: 'full_access',
    }),
    'ask_always',
  );
});

test('tool kind follows the name segment and does not treat thread as read', () => {
  assert.equal(toolKind('bash'), 'execute');
  assert.equal(toolKind('shell_command'), 'execute');
  assert.equal(toolKind('read_file'), 'read');
  assert.equal(toolKind('grep'), 'search');
  assert.equal(toolKind('apply_patch'), 'edit');
  assert.equal(toolKind('delete_file'), 'delete');
  assert.equal(toolKind('rename_path'), 'move');
  assert.equal(toolKind('web_fetch'), 'fetch');
  assert.equal(toolKind('think'), 'think');
  assert.equal(toolKind('thread'), 'other');
  assert.equal(toolKind('unknown_tool'), 'other');
});

test('argv puts -C first and keeps the prompt as one argument', () => {
  const argv = buildArgv({
    bin: '/usr/bin/doubao',
    cwd: '/work/project',
    prompt: 'hello "world"',
    permissionMode: 'ask_risky',
    resume: 'conv-9',
    model: 'doubao-pro',
    effort: 'high',
    cwdExists: () => true,
  });
  assert.deepEqual(argv, [
    '/usr/bin/doubao',
    '-C',
    '/work/project',
    '--resume',
    'conv-9',
    '-p',
    'hello "world"',
    '--output-format',
    'stream-json',
    '--permission-mode',
    'ask_risky',
    '--model',
    'doubao-pro',
    '--effort',
    'high',
  ]);
  assert.ok(argv.indexOf('-C') < argv.indexOf('-p'));
  assert.ok(!argv.includes('--list'));
  assert.ok(!argv.includes('--export'));
});

test('argv rejects a relative or missing working directory', () => {
  assert.throws(() =>
    buildArgv({
      bin: 'doubao',
      cwd: 'relative',
      prompt: 'hi',
      permissionMode: 'ask_risky',
      cwdExists: () => true,
    }),
  );
  assert.throws(() =>
    buildArgv({
      bin: 'doubao',
      cwd: '/missing',
      prompt: 'hi',
      permissionMode: 'ask_risky',
      cwdExists: () => false,
    }),
  );
});

test('model list parser accepts the shapes the CLI has used', () => {
  assert.deepEqual(
    parseModelList({
      models: ['pro'],
      defaultModel: 'pro',
      rememberedEffort: 'high',
    }),
    {
      models: [{ value: 'pro', name: 'pro' }],
      defaultModel: 'pro',
      rememberedEffort: 'high',
    },
  );
  assert.deepEqual(parseModelList(['a', 'b']).models, [
    { value: 'a', name: 'a' },
    { value: 'b', name: 'b' },
  ]);
  assert.deepEqual(
    parseModelList({
      model_list: { item_list: [{ model_id: 'm1', display_name: 'M One' }] },
      default_model: 'm1',
      remembered_effort: 'low',
    }),
    {
      models: [{ value: 'm1', name: 'M One' }],
      defaultModel: 'm1',
      rememberedEffort: 'low',
    },
  );
  assert.deepEqual(
    parseModelList({ models: [{ id: 'x', name: 'X' }, { value: 'y', label: 'Y' }] })
      .models,
    [
      { value: 'x', name: 'X' },
      { value: 'y', name: 'Y' },
    ],
  );
  assert.deepEqual(parseModelList('not-json'), {
    models: [],
    defaultModel: '',
    rememberedEffort: '',
  });
  assert.deepEqual(
    parseModelList({
      type: 'result',
      subtype: 'success',
      is_error: false,
      result: {
        type: 'model_list',
        models: [
          { id: '9', name: 'Auto', is_default: true },
          { id: 'seed-lite-7b', name: '豆包 2.1 Lite', is_default: false },
        ],
      },
    }),
    {
      models: [
        { value: '9', name: 'Auto' },
        { value: 'seed-lite-7b', name: '豆包 2.1 Lite' },
      ],
      defaultModel: '9',
      rememberedEffort: '',
    },
  );
  assert.deepEqual(
    parseModelList('{"type":"result","is_error":true,"result":{"models":[{"id":"x"}]}}'),
    { models: [], defaultModel: '', rememberedEffort: '' },
  );
});

test('stream mapper emits text, tools, denials, and stop reasons', () => {
  const mapper = createStreamMapper();
  const init = mapper.push(
    JSON.stringify({ type: 'system', subtype: 'init', session_id: 'conv-1' }),
  );
  assert.equal(init.conversationId, 'conv-1');

  const delta = mapper.push(
    JSON.stringify({
      type: 'stream_event',
      event: {
        type: 'content_block_delta',
        delta: { type: 'text_delta', text: 'hi' },
      },
    }),
  );
  assert.equal(delta.updates[0].sessionUpdate, 'agent_message_chunk');
  assert.deepEqual(delta.updates[0].content, { type: 'text', text: 'hi' });

  const repeated = mapper.push(
    JSON.stringify({
      type: 'assistant',
      message: { content: [{ type: 'text', text: 'hi' }] },
    }),
  );
  assert.equal(repeated.updates.length, 0);

  const tool = mapper.push(
    JSON.stringify({
      type: 'assistant',
      message: {
        content: [
          {
            type: 'tool_use',
            id: 't1',
            name: 'bash',
            input: { command: 'ls' },
          },
        ],
      },
    }),
  );
  assert.equal(tool.updates[0].sessionUpdate, 'tool_call');
  assert.equal(tool.updates[0].toolCallId, 't1');
  assert.equal(tool.updates[0].kind, 'execute');
  assert.equal(tool.updates[0].status, 'in_progress');
  assert.deepEqual(tool.updates[0].rawInput, { command: 'ls' });

  const result = mapper.push(
    JSON.stringify({
      type: 'user',
      message: {
        content: [{ type: 'tool_result', tool_use_id: 't1', content: 'ok' }],
      },
    }),
  );
  assert.equal(result.updates[0].sessionUpdate, 'tool_call_update');
  assert.equal(result.updates[0].status, 'completed');
  assert.equal(result.updates[0].rawOutput, 'ok');

  const denied = mapper.push(
    JSON.stringify({
      type: 'result',
      subtype: 'success',
      permission_denials: [{ tool_name: 'bash', reason: 'blocked' }],
    }),
  );
  assert.equal(denied.stopReason, 'end_turn');
  assert.match(denied.updates[0].content.text, /blocked/);

  assert.equal(
    consumeStreamLine(JSON.stringify({ type: 'result', subtype: 'error', is_error: true }))
      .stopReason,
    'refusal',
  );
  assert.equal(
    consumeStreamLine(
      JSON.stringify({ type: 'result', subtype: 'interaction_required' }),
    ).stopReason,
    'refusal',
  );
  assert.equal(
    consumeStreamLine(JSON.stringify({ type: 'result', subtype: 'max_tokens' }))
      .stopReason,
    'max_tokens',
  );
  assert.equal(
    consumeStreamLine(JSON.stringify({ type: 'result', subtype: 'cancelled' }))
      .stopReason,
    'cancelled',
  );
});

test('assistant text is emitted when no stream delta arrived', () => {
  const mapped = consumeStreamLine(
    JSON.stringify({
      type: 'assistant',
      message: { content: [{ type: 'text', text: 'plain' }] },
    }),
    { sawTextDelta: false },
  );
  assert.equal(mapped.updates[0].content.text, 'plain');
  assert.equal(mapped.sawTextDelta, false);
});

test('role prefix is only applied to the first prompt of a new session', async () => {
  const first = await promptText({
    prompt: 'do the work',
    role: 'You are the reviewer.',
    resume: '',
    prompted: false,
  });
  assert.match(first.text, /You are the reviewer/);
  assert.match(first.text, /do the work/);
  assert.equal(first.prompted, true);
  const again = await promptText({
    prompt: 'next',
    role: 'You are the reviewer.',
    resume: '',
    prompted: true,
  });
  assert.equal(again.text, 'next');
  const resumed = await promptText({
    prompt: 'continue',
    role: 'You are the reviewer.',
    resume: 'conv-1',
    prompted: false,
  });
  assert.equal(resumed.text, 'continue');
});

test('config options always advertise effort and keep the launch model', () => {
  const empty = configOptions({ models: [], currentModel: '', currentEffort: '' });
  assert.equal(empty.some((option) => option.id === 'model'), false);
  const effort = empty.find((option) => option.id === 'effort');
  assert.equal(effort.category, 'thought_level');
  assert.deepEqual(
    effort.options.map((option) => option.value),
    ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'],
  );
  assert.equal(effort.currentValue, 'medium');

  const withModel = configOptions({
    models: [{ value: 'listed', name: 'Listed' }],
    currentModel: 'from-env',
    currentEffort: 'high',
  });
  const model = withModel.find((option) => option.id === 'model');
  assert.equal(model.category, 'model');
  assert.equal(model.currentValue, 'from-env');
  assert.ok(model.options.some((option) => option.value === 'from-env'));
  assert.equal(withModel.find((option) => option.id === 'effort').currentValue, 'high');
});

test('session controller launches doubao and streams ACP updates', async () => {
  const root = await mkdtemp(path.join(tmpdir(), 'doubao-acp-'));
  const calls = [];
  const controller = createSessionController({
    env: {
      DOUBAO_BIN: '/bin/doubao',
      DOUBAO_SESSION_DIR: root,
      DOUBAO_MODEL: 'from-env',
      TEAMILOT_ACP_APPROVAL: 'full_access',
    },
    cwdExists: () => true,
    spawn(argv) {
      calls.push(argv);
      if (argv.includes('model')) {
        return fakeCommand(
          JSON.stringify({ models: ['listed'], defaultModel: 'listed' }),
          0,
        );
      }
      if (argv.includes('auth')) {
        return fakeCommand('', 0);
      }
      return fakeCommand(
        [
          JSON.stringify({ type: 'system', subtype: 'init', session_id: 'conv-7' }),
          JSON.stringify({
            type: 'stream_event',
            event: {
              type: 'content_block_delta',
              delta: { type: 'text_delta', text: 'yo' },
            },
          }),
          JSON.stringify({ type: 'result', subtype: 'success' }),
        ].join('\n'),
        0,
      );
    },
  });

  const init = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 1,
    method: 'initialize',
    params: {},
  });
  assert.equal(init.result.protocolVersion, 1);
  assert.equal(init.result.agentCapabilities.loadSession, true);
  assert.equal(init.result.authMethods[0].id, 'doubao-login');

  const created = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 2,
    method: 'session/new',
    params: { cwd: '/work', mcpServers: [{ name: 'ignored' }] },
  });
  assert.equal(created.result.modes.currentModeId, 'always_allow');
  assert.ok(created.result.configOptions.some((option) => option.id === 'model'));
  assert.ok(calls.some((argv) => argv.includes('model') && argv.includes('--json')));
  assert.equal(calls.some((argv) => argv.includes('-p')), false);

  const notes = [];
  const prompted = await roundTrip(
    controller,
    {
      jsonrpc: '2.0',
      id: 3,
      method: 'session/prompt',
      params: {
        sessionId: created.result.sessionId,
        prompt: [{ type: 'text', text: 'ping' }],
      },
    },
    notes,
  );
  assert.equal(prompted.result.stopReason, 'end_turn');
  assert.ok(notes.some((note) => note.params.update.content?.text === 'yo'));
  const promptArgv = calls.find((argv) => argv.includes('-p'));
  assert.equal(promptArgv[1], '-C');
  assert.equal(promptArgv[2], '/work');
  assert.ok(promptArgv.includes('--permission-mode'));
  assert.equal(
    promptArgv[promptArgv.indexOf('--permission-mode') + 1],
    'always_allow',
  );
  assert.equal(promptArgv.includes('--model'), true);
  assert.equal(await readFile(path.join(root, 'conversation-id'), 'utf8'), 'conv-7');
  const transcript = await readFile(path.join(root, 'doubao-transcript.jsonl'), 'utf8');
  assert.match(transcript, /"role":"user"/);
  assert.match(transcript, /yo/);

  const loaded = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 4,
    method: 'session/load',
    params: { cwd: '/work', sessionId: 'conv-7' },
  });
  assert.ok(loaded.result.configOptions);
  calls.length = 0;
  await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 5,
    method: 'session/prompt',
    params: {
      sessionId: 'conv-7',
      prompt: [{ type: 'text', text: 'again' }],
    },
  });
  const resumed = calls.find((argv) => argv.includes('-p'));
  assert.deepEqual(resumed.slice(3, 5), ['--resume', 'conv-7']);

  await rm(root, { recursive: true, force: true });
});

test('prompt starts the shared service before doubao -p', async () => {
  const calls = [];
  const controller = createSessionController({
    env: { DOUBAO_BIN: '/bin/doubao' },
    cwdExists: () => true,
    spawn(argv) {
      calls.push(argv);
      if (argv[1] === '--service-start') return fakeCommand('', 0);
      if (argv.includes('model')) return fakeCommand('{"models":[]}', 0);
      return fakeCommand(JSON.stringify({ type: 'result', subtype: 'success' }), 0);
    },
  });
  const created = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 1,
    method: 'session/new',
    params: { cwd: '/work' },
  });
  await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 2,
    method: 'session/prompt',
    params: {
      sessionId: created.result.sessionId,
      prompt: [{ type: 'text', text: 'ping' }],
    },
  });
  const promptAt = calls.findIndex((argv) => argv.includes('-p'));
  assert.ok(promptAt > 0);
  assert.deepEqual(calls[promptAt - 1], ['/bin/doubao', '--service-start']);
  assert.equal(calls[promptAt].includes('-C'), true);
});

test('an already-running shared service still allows the prompt', async () => {
  const calls = [];
  const controller = createSessionController({
    env: { DOUBAO_BIN: '/bin/doubao' },
    cwdExists: () => true,
    spawn(argv) {
      calls.push(argv);
      if (argv[1] === '--service-start') {
        return fakeCommand('conflict: 服务任务已在运行。请先停止现有进程，再重试。', 7);
      }
      if (argv.includes('model')) return fakeCommand('{"models":[]}', 0);
      return fakeCommand(JSON.stringify({ type: 'result', subtype: 'success' }), 0);
    },
  });
  const created = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 1,
    method: 'session/new',
    params: { cwd: '/work' },
  });
  const prompted = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 2,
    method: 'session/prompt',
    params: {
      sessionId: created.result.sessionId,
      prompt: [{ type: 'text', text: 'ping' }],
    },
  });
  assert.equal(prompted.result.stopReason, 'end_turn');
  const promptAt = calls.findIndex((argv) => argv.includes('-p'));
  assert.ok(promptAt > 0);
  assert.deepEqual(calls[promptAt - 1].slice(1), ['--service-start']);
});

test('a failed shared service start does not launch the prompt', async () => {
  const calls = [];
  const controller = createSessionController({
    env: { DOUBAO_BIN: '/bin/doubao' },
    cwdExists: () => true,
    spawn(argv) {
      calls.push(argv);
      if (argv[1] === '--service-start') {
        return fakeCommand('无法启动共享服务，请稍后重试', 1);
      }
      if (argv.includes('model')) return fakeCommand('{"models":[]}', 0);
      return fakeCommand(JSON.stringify({ type: 'result', subtype: 'success' }), 0);
    },
  });
  const created = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 1,
    method: 'session/new',
    params: { cwd: '/work' },
  });
  calls.length = 0;
  const prompted = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 2,
    method: 'session/prompt',
    params: {
      sessionId: created.result.sessionId,
      prompt: [{ type: 'text', text: 'ping' }],
    },
  });
  assert.equal(prompted.error.code, -32603);
  assert.match(prompted.error.message, /无法启动共享服务/);
  assert.equal(calls.some((argv) => argv.includes('-p')), false);
});

test('authenticate reports a login hint when doubao is not signed in', async () => {
  const controller = createSessionController({
    env: { DOUBAO_BIN: 'doubao' },
    spawn(argv) {
      if (argv[1] === '--service-start') return fakeCommand('', 0);
      assert.deepEqual(argv.slice(1), ['auth', 'status', '--verify']);
      return fakeCommand('not logged in', 1);
    },
  });
  const response = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 1,
    method: 'authenticate',
    params: { methodId: 'doubao-login' },
  });
  assert.equal(response.error.code, -32000);
  assert.match(response.error.message, /doubao login/);
});

test('cancel, unknown session, and a second prompt are rejected cleanly', async () => {
  let killed = false;
  let release;
  const gate = new Promise((resolve) => {
    release = resolve;
  });
  const controller = createSessionController({
    env: { DOUBAO_BIN: 'doubao' },
    cwdExists: () => true,
    spawn(argv) {
      if (argv[1] === '--service-start') return fakeCommand('', 0);
      if (argv.includes('model')) return fakeCommand('{"models":[]}', 0);
      return {
        async *lines() {
          await gate;
          yield JSON.stringify({ type: 'result', subtype: 'cancelled' });
        },
        stderr: async () => '',
        kill() {
          killed = true;
          release();
        },
        exitCode: Promise.resolve(0),
      };
    },
  });
  const created = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 1,
    method: 'session/new',
    params: { cwd: '/work' },
  });
  const sessionId = created.result.sessionId;
  const pending = roundTrip(controller, {
    jsonrpc: '2.0',
    id: 2,
    method: 'session/prompt',
    params: { sessionId, prompt: [{ type: 'text', text: 'wait' }] },
  });
  const busy = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 3,
    method: 'session/prompt',
    params: { sessionId, prompt: [{ type: 'text', text: 'nope' }] },
  });
  assert.ok(busy.error);
  const missing = await roundTrip(controller, {
    jsonrpc: '2.0',
    id: 4,
    method: 'session/prompt',
    params: { sessionId: 'missing', prompt: [{ type: 'text', text: 'x' }] },
  });
  assert.equal(missing.error.code, -32602);
  const cancel = await roundTrip(controller, {
    jsonrpc: '2.0',
    method: 'session/cancel',
    params: { sessionId },
  });
  assert.equal(cancel, null);
  assert.equal(killed, true);
  const finished = await pending;
  assert.equal(finished.result.stopReason, 'cancelled');
});

test('stdio adapter speaks newline JSON-RPC to a fake doubao', async () => {
  const root = await mkdtemp(path.join(tmpdir(), 'doubao-acp-io-'));
  const fake = path.join(root, 'fake-doubao.mjs');
  const log = path.join(root, 'argv.log');
  await writeFile(
    fake,
    `#!/usr/bin/env node
import { appendFileSync } from 'node:fs';
const argv = process.argv.slice(2);
appendFileSync(process.env.ARGV_LOG, JSON.stringify(argv) + '\\n');
if (argv[0] === 'model') {
  process.stdout.write('{"models":["listed"],"defaultModel":"listed"}\\n');
  process.exit(0);
}
if (argv[0] === 'auth') process.exit(0);
process.stdout.write(JSON.stringify({ type: 'system', subtype: 'init', session_id: 'live-1' }) + '\\n');
process.stdout.write(JSON.stringify({ type: 'stream_event', event: { type: 'content_block_delta', delta: { type: 'text_delta', text: 'pong' } } }) + '\\n');
process.stdout.write(JSON.stringify({ type: 'result', subtype: 'success' }) + '\\n');
`,
  );
  await chmod(fake, 0o755);
  const adapterPath = path.resolve(
    path.dirname(new URL(import.meta.url).pathname),
    '../doubao-acp.mjs',
  );
  const child = spawn(process.execPath, [adapterPath], {
    env: {
      ...process.env,
      DOUBAO_BIN: fake,
      DOUBAO_SESSION_DIR: root,
      ARGV_LOG: log,
      TEAMILOT_ACP_APPROVAL: 'ask',
    },
    stdio: ['pipe', 'pipe', 'pipe'],
  });
  const lines = readLines(child.stdout);
  child.stdin.write(
    `${JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: 1 } })}\n`,
  );
  child.stdin.write(
    `${JSON.stringify({ jsonrpc: '2.0', id: 2, method: 'session/new', params: { cwd: root } })}\n`,
  );
  const init = await lines.next();
  const created = await lines.next();
  const sessionId = JSON.parse(created.value).result.sessionId;
  child.stdin.write(
    `${JSON.stringify({
      jsonrpc: '2.0',
      id: 3,
      method: 'session/prompt',
      params: { sessionId, prompt: [{ type: 'text', text: 'ping' }] },
    })}\n`,
  );
  const seen = [];
  let stop;
  for (;;) {
    const item = await lines.next();
    const message = JSON.parse(item.value);
    seen.push(message);
    if (message.id === 3) {
      stop = message;
      break;
    }
  }
  assert.equal(JSON.parse(init.value).result.agentInfo.name, 'Doubao CLI');
  assert.equal(stop.result.stopReason, 'end_turn');
  assert.ok(seen.some((message) => message.method === 'session/update' && message.params.update.content?.text === 'pong'));
  child.kill();
  await rm(root, { recursive: true, force: true });
});

test(
  'stdio cancel kills a blocked doubao before it exits on its own',
  { timeout: 10000 },
  async () => {
    const root = await mkdtemp(path.join(tmpdir(), 'doubao-acp-cancel-'));
    const fake = path.join(root, 'fake-doubao.mjs');
    const pidFile = path.join(root, 'pid');
    const selfExit = path.join(root, 'self-exit');
    await writeFile(
      fake,
      `#!/usr/bin/env node
import { writeFileSync } from 'node:fs';
const argv = process.argv.slice(2);
if (argv[0] === '--service-start') process.exit(0);
if (argv[0] === 'model') {
  process.stdout.write('{"models":[]}\\n');
  process.exit(0);
}
if (argv[0] === 'auth') process.exit(0);
writeFileSync(process.env.PID_FILE, String(process.pid));
setTimeout(() => {
  writeFileSync(process.env.SELF_EXIT, '1');
  process.stdout.write(JSON.stringify({ type: 'result', subtype: 'success' }) + '\\n');
  process.exit(0);
}, 20000);
setInterval(() => {}, 1000);
`,
    );
    await chmod(fake, 0o755);
    const adapterPath = path.resolve(
      path.dirname(new URL(import.meta.url).pathname),
      '../doubao-acp.mjs',
    );
    const child = spawn(process.execPath, [adapterPath], {
      env: {
        ...process.env,
        DOUBAO_BIN: fake,
        DOUBAO_SESSION_DIR: root,
        PID_FILE: pidFile,
        SELF_EXIT: selfExit,
        TEAMILOT_ACP_APPROVAL: 'ask',
      },
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let stderr = '';
    child.stderr.on('data', (chunk) => {
      stderr += chunk.toString();
    });
    const lines = readLines(child.stdout);
    let pid = 0;
    try {
      child.stdin.write(
        `${JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} })}\n`,
      );
      child.stdin.write(
        `${JSON.stringify({ jsonrpc: '2.0', id: 2, method: 'session/new', params: { cwd: root } })}\n`,
      );
      await lines.next();
      const created = JSON.parse((await lines.next()).value);
      const sessionId = created.result.sessionId;
      child.stdin.write(
        `${JSON.stringify({
          jsonrpc: '2.0',
          id: 3,
          method: 'session/prompt',
          params: { sessionId, prompt: [{ type: 'text', text: 'block' }] },
        })}\n`,
      );
      const started = await waitFor(async () => {
        try {
          pid = Number(await readFile(pidFile, 'utf8'));
          return Number.isInteger(pid) && pid > 0;
        } catch {
          return false;
        }
      }, 3000);
      assert.equal(started, true, `fake doubao did not start: ${stderr}`);
      child.stdin.write(
        `${JSON.stringify({
          jsonrpc: '2.0',
          method: 'session/cancel',
          params: { sessionId },
        })}\n`,
      );
      const died = await waitFor(() => !processAlive(pid), 3000);
      let selfExited = true;
      try {
        await readFile(selfExit, 'utf8');
      } catch {
        selfExited = false;
      }
      assert.equal(selfExited, false, 'doubao exited on its own before cancel');
      assert.equal(
        died,
        true,
        `session/cancel did not kill blocked doubao pid ${pid}; stderr=${stderr}`,
      );
      const finished = await Promise.race([
        lines.next(),
        new Promise((resolve) => setTimeout(() => resolve({ timeout: true }), 3000)),
      ]);
      assert.notEqual(finished.timeout, true, `prompt did not finish after cancel; stderr=${stderr}`);
      const message = JSON.parse(finished.value);
      assert.equal(message.id, 3, JSON.stringify(message));
      assert.equal(message.result?.stopReason, 'cancelled', JSON.stringify(message));
    } finally {
      child.kill('SIGKILL');
      try {
        const leftover = Number(await readFile(pidFile, 'utf8'));
        if (leftover > 0) {
          try {
            process.kill(-leftover, 'SIGKILL');
          } catch {
            /* group already gone */
          }
          try {
            process.kill(leftover, 'SIGKILL');
          } catch {
            /* process already gone */
          }
        }
      } catch {
        /* pid file was never written */
      }
      await rm(root, { recursive: true, force: true });
    }
  },
);

test(
  'stdio SIGTERM reaps a blocked doubao before it exits on its own',
  { timeout: 10000 },
  async () => {
    const root = await mkdtemp(path.join(tmpdir(), 'doubao-acp-reap-'));
    const fake = path.join(root, 'fake-doubao.mjs');
    const pidFile = path.join(root, 'pid');
    const selfExit = path.join(root, 'self-exit');
    await writeFile(
      fake,
      `#!/usr/bin/env node
import { writeFileSync } from 'node:fs';
const argv = process.argv.slice(2);
if (argv[0] === '--service-start') process.exit(0);
if (argv[0] === 'model') {
  process.stdout.write('{"models":[]}\\n');
  process.exit(0);
}
if (argv[0] === 'auth') process.exit(0);
writeFileSync(process.env.PID_FILE, String(process.pid));
setTimeout(() => {
  writeFileSync(process.env.SELF_EXIT, '1');
  process.stdout.write(JSON.stringify({ type: 'result', subtype: 'success' }) + '\\n');
  process.exit(0);
}, 20000);
setInterval(() => {}, 1000);
`,
    );
    await chmod(fake, 0o755);
    const adapterPath = path.resolve(
      path.dirname(new URL(import.meta.url).pathname),
      '../doubao-acp.mjs',
    );
    const child = spawn(process.execPath, [adapterPath], {
      env: {
        ...process.env,
        DOUBAO_BIN: fake,
        DOUBAO_SESSION_DIR: root,
        PID_FILE: pidFile,
        SELF_EXIT: selfExit,
        TEAMILOT_ACP_APPROVAL: 'ask',
      },
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let stderr = '';
    child.stderr.on('data', (chunk) => {
      stderr += chunk.toString();
    });
    const lines = readLines(child.stdout);
    let pid = 0;
    try {
      child.stdin.write(
        `${JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} })}\n`,
      );
      child.stdin.write(
        `${JSON.stringify({ jsonrpc: '2.0', id: 2, method: 'session/new', params: { cwd: root } })}\n`,
      );
      await lines.next();
      const created = JSON.parse((await lines.next()).value);
      const sessionId = created.result.sessionId;
      child.stdin.write(
        `${JSON.stringify({
          jsonrpc: '2.0',
          id: 3,
          method: 'session/prompt',
          params: { sessionId, prompt: [{ type: 'text', text: 'block' }] },
        })}\n`,
      );
      const started = await waitFor(async () => {
        try {
          pid = Number(await readFile(pidFile, 'utf8'));
          return Number.isInteger(pid) && pid > 0;
        } catch {
          return false;
        }
      }, 3000);
      assert.equal(started, true, `fake doubao did not start: ${stderr}`);
      child.kill('SIGTERM');
      const died = await waitFor(() => !processAlive(pid), 3000);
      const adapterExited = await waitFor(() => child.exitCode !== null, 3000);
      let selfExited = true;
      try {
        await readFile(selfExit, 'utf8');
      } catch {
        selfExited = false;
      }
      assert.equal(selfExited, false, 'doubao exited on its own before SIGTERM reap');
      assert.equal(
        died,
        true,
        `SIGTERM did not reap blocked doubao pid ${pid}; stderr=${stderr}`,
      );
      assert.equal(adapterExited, true, `adapter stayed up after SIGTERM; stderr=${stderr}`);
      assert.equal(child.exitCode, 143, `adapter exit ${child.exitCode} signal ${child.signalCode}`);
    } finally {
      child.kill('SIGKILL');
      try {
        const leftover = Number(await readFile(pidFile, 'utf8'));
        if (leftover > 0) {
          try {
            process.kill(-leftover, 'SIGKILL');
          } catch {
            /* group already gone */
          }
          try {
            process.kill(leftover, 'SIGKILL');
          } catch {
            /* process already gone */
          }
        }
      } catch {
        /* pid file was never written */
      }
      await rm(root, { recursive: true, force: true });
    }
  },
);

function fakeCommand(stdout, code) {
  const chunks = stdout.length === 0 ? [] : stdout.split('\n');
  return {
    async *lines() {
      for (const line of chunks) yield line;
    },
    stderr: async () => (code === 0 ? '' : stdout),
    kill() {},
    exitCode: Promise.resolve(code),
  };
}

async function roundTrip(controller, message, notes = []) {
  let response = null;
  await controller.dispatch(message, {
    respond(value) {
      response = value;
    },
    notify(value) {
      notes.push(value);
    },
  });
  return response;
}

function processAlive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

async function waitFor(predicate, timeoutMs) {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await predicate()) return true;
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  return false;
}

async function* readLines(stream) {
  let buffer = '';
  for await (const chunk of stream) {
    buffer += chunk.toString();
    let index;
    while ((index = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, index);
      buffer = buffer.slice(index + 1);
      if (line.trim()) yield line;
    }
  }
}
