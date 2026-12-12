import { execFile, spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HOST = '127.0.0.1';
const PORT = 47841;
const BASE_URL = `http://${HOST}:${PORT}`;
const HEADER_TOKEN = 'x-femme-pet-token';
const TASK_NAME = 'FemmePetLauncher';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

function resolveHookRoot() {
  const relRoot = path.resolve(__dirname, '..');
  const candidates = [];
  if (process.env.PLUGIN_ROOT && !process.env.PLUGIN_ROOT.includes('${')) {
    candidates.push(path.resolve(process.env.PLUGIN_ROOT));
  }
  candidates.push(relRoot);
  candidates.push(path.join(os.homedir(), '.gemini', 'config', 'plugins', 'femme-pet'));

  for (const dir of candidates) {
    try {
      if (fs.existsSync(path.join(dir, 'app', 'FemmePet.exe'))) {
        return dir;
      }
    } catch {
      // ignore inaccessible candidate
    }
  }
  for (const dir of candidates) {
    try {
      if (fs.existsSync(path.join(dir, 'plugin.json'))) {
        return dir;
      }
    } catch {
      // ignore inaccessible candidate
    }
  }
  return relRoot;
}

const HOOK_ROOT = resolveHookRoot();
const EXE_PATH = path.join(HOOK_ROOT, 'app', 'FemmePet.exe');
const BRIDGE_FILE = path.join(os.homedir(), '.femme-pet', 'http-bridge.json');
const LOCAL_APP_DATA = process.env.LOCALAPPDATA || path.join(os.homedir(), 'AppData', 'Local');
const CONFIG_FILE = path.join(LOCAL_APP_DATA, 'FemmePet', 'config.json');

function readStdin(timeoutMs = 200) {
  return new Promise((resolve) => {
    if (process.stdin.isTTY) {
      resolve('');
      return;
    }
    const chunks = [];
    let settled = false;
    const finish = () => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      process.stdin.removeAllListeners('data');
      process.stdin.removeAllListeners('end');
      process.stdin.removeAllListeners('error');
      try {
        process.stdin.pause();
      } catch {
        // ignore
      }
      resolve(Buffer.concat(chunks).toString('utf8'));
    };
    const timer = setTimeout(finish, timeoutMs);
    if (typeof timer.unref === 'function') timer.unref();
    process.stdin.on('data', (chunk) => {
      chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    });
    process.stdin.on('end', finish);
    process.stdin.on('error', finish);
    process.stdin.resume();
  });
}

function compactText(text, maxLen = 36) {
  const clean = String(text || '')
    .replace(/[\r\n\t]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (clean.length <= maxLen) return clean;
  return `${clean.slice(0, Math.max(1, maxLen - 3))}...`;
}

function extractRawPath(args) {
  if (!args || typeof args !== 'object') return '';
  const raw =
    args.Path ||
    args.AbsolutePath ||
    args.TargetFile ||
    args.FilePath ||
    args.file_path ||
    args.path ||
    '';
  return typeof raw === 'string' ? raw : '';
}

function extractBasename(args) {
  const raw = extractRawPath(args);
  if (!raw) return '';
  const normalized = raw.replace(/[\\/]+$/, '');
  return path.basename(normalized);
}

function extractResponseText(payload) {
  if (!payload || typeof payload !== 'object') return '';
  const raw =
    payload.toolResponse ??
    payload.tool_response ??
    payload.toolResult ??
    payload.tool_result ??
    payload.output ??
    '';
  if (typeof raw === 'string') return raw;
  if (raw && typeof raw === 'object') {
    try {
      return JSON.stringify(raw);
    } catch {
      return '';
    }
  }
  return '';
}

function isReadOrSearchTool(name) {
  const lower = String(name || '').trim().toLowerCase();
  if (!lower) return false;
  return (
    lower === 'read_file' ||
    lower === 'view_file' ||
    lower === 'view_file_outline' ||
    lower === 'view_code_item' ||
    lower === 'read_resource' ||
    lower === 'read_terminal' ||
    lower === 'grep_search' ||
    lower === 'find_by_name' ||
    lower === 'list_dir' ||
    lower === 'search_web' ||
    lower === 'search_marketplace' ||
    lower === 'read_url_content' ||
    lower === 'list_resources' ||
    lower === 'list_plugin_accounts' ||
    lower === 'browser' ||
    lower.startsWith('browser_')
  );
}

function detectEvent(payload) {
  const explicit =
    payload.hookEventName ||
    payload.hook_event_name ||
    payload.event ||
    process.argv[2] ||
    '';
  if (explicit) return String(explicit);
  if (payload.toolCall || payload.toolName || payload.tool_name) return 'PreToolUse';
  if ('terminationReason' in payload || 'executionNum' in payload || 'fullyIdle' in payload) {
    return 'Stop';
  }
  if ('invocationNum' in payload) return 'PreInvocation';
  if ('stepIdx' in payload) return 'PostToolUse';
  return 'SessionStart';
}

function mapToolUse(toolCall) {
  const name = String(toolCall?.name || toolCall?.toolName || '').trim();
  const lower = name.toLowerCase();
  const args = toolCall?.args && typeof toolCall.args === 'object' ? toolCall.args : {};

  if (
    lower === 'read_file' ||
    lower === 'view_file' ||
    lower === 'view_file_outline' ||
    lower === 'view_code_item' ||
    lower === 'read_terminal' ||
    lower === 'read_resource'
  ) {
    const file = extractBasename(args);
    return {
      state: 'working',
      emotion: 'searching',
      label: compactText(file ? `Inspecting ${file}` : lower === 'read_terminal' ? 'Checking terminal' : 'Reading file')
    };
  }

  if (lower === 'browser' || lower.startsWith('browser_')) {
    return {
      state: 'working',
      emotion: 'searching',
      label: 'Scouting browser...'
    };
  }

  if (
    lower === 'find_by_name' ||
    lower === 'list_dir' ||
    lower === 'list_resources'
  ) {
    return {
      state: 'working',
      emotion: 'searching',
      label: 'Scanning files...'
    };
  }

  if (
    lower === 'grep_search' ||
    lower === 'search_web' ||
    lower === 'search_marketplace' ||
    lower === 'read_url_content' ||
    lower === 'list_plugin_accounts'
  ) {
    return {
      state: 'working',
      emotion: 'searching',
      label: 'Searching clues...'
    };
  }

  if (
    lower === 'edit_file' ||
    lower === 'write_file' ||
    lower === 'replace_file_content' ||
    lower === 'multi_replace_file_content' ||
    lower === 'write_to_file'
  ) {
    const rawPath = extractRawPath(args);
    const file = extractBasename(args);
    const isDoc = /\.(md|txt|rst|json)$/i.test(file || rawPath);
    if (isDoc) {
      return {
        state: 'working',
        emotion: 'planning',
        label: compactText(file ? `Drafting ${file}` : 'Drafting notes')
      };
    }
    return {
      state: 'working',
      emotion: 'coding',
      label: compactText(file ? `Coding ${file}` : 'Coding file')
    };
  }

  if (
    lower === 'run_command' ||
    lower === 'command_status' ||
    lower === 'send_command_input' ||
    lower === 'manage_task'
  ) {
    const cmd = String(args.CommandLine || args.command || args.cmd || args.Action || '').trim();
    const summary = typeof args.toolSummary === 'string' ? args.toolSummary.trim() : '';
    if (/\b(pytest|vitest|jest|mocha|unittest|cargo\s+test|go\s+test|npm\s+test|pnpm\s+test)\b/i.test(cmd)) {
      return {
        state: 'working',
        emotion: 'testing',
        label: 'Testing batch...'
      };
    }
    if (/\b(build|csc|compile|tsc|vite|webpack|cargo\s+build|dotnet|npm\s+run)\b/i.test(cmd)) {
      return {
        state: 'working',
        emotion: 'building',
        label: 'Brewing build...'
      };
    }
    if (/\b(lint|typecheck|verify|check)\b/i.test(cmd)) {
      return {
        state: 'working',
        emotion: 'verifying',
        label: 'Verifying checks...'
      };
    }
    if (/\bgit\b/i.test(cmd)) {
      return {
        state: 'working',
        emotion: 'coding',
        label: 'Pouring git...'
      };
    }
    if (summary) {
      return {
        state: 'working',
        emotion: 'executing',
        label: compactText(summary)
      };
    }
    return {
      state: 'working',
      emotion: 'executing',
      label: compactText(cmd ? `Running ${cmd}` : 'Running command')
    };
  }

  if (
    lower === 'invoke_subagent' ||
    lower === 'run_workflow' ||
    lower === 'swarm' ||
    lower === 'schedule' ||
    lower === 'manage_subagents'
  ) {
    return {
      state: 'background',
      emotion: 'background',
      label: 'Agents pouring...'
    };
  }

  if (lower === 'update_steps' || lower === 'update_focus') {
    return {
      state: 'working',
      emotion: 'planning',
      label: 'Plotting steps...'
    };
  }

  if (lower === 'ask_question') {
    return {
      state: 'needs_input',
      emotion: 'needs_input',
      label: 'Your call, darling!'
    };
  }

  return {
    state: 'working',
    emotion: 'thinking',
    label: compactText(name ? `Using ${name}` : 'Plotting...')
  };
}

function mapPayloadToStatus(payload) {
  const event = detectEvent(payload);
  const conversationId = typeof payload.conversationId === 'string' ? payload.conversationId : '';
  const workspacePath =
    Array.isArray(payload.workspacePaths) && typeof payload.workspacePaths[0] === 'string'
      ? payload.workspacePaths[0]
      : '';
  const title = compactText(
    typeof payload.title === 'string' && payload.title
      ? payload.title
      : workspacePath
        ? path.basename(workspacePath.replace(/[\\/]+$/, ''))
        : '',
    48
  );

  let state = 'idle';
  let emotion = 'ready';
  let label = 'Bar open. Ready!';
  let taskIncrement = 0;
  let toolIncrement = 0;

  switch (event) {
    case 'SessionStart':
      state = 'idle';
      emotion = 'ready';
      label = 'Bar open. Ready!';
      break;
    case 'PreInvocation':
    case 'PostInvocation':
      state = 'working';
      emotion = 'thinking';
      label = 'Plotting next move...';
      break;
    case 'PreToolUse': {
      const toolCall =
        payload.toolCall || {
          name: payload.toolName || payload.tool_name || '',
          args: payload.toolArgs || payload.args || {}
        };
      const mapped = mapToolUse(toolCall);
      state = mapped.state;
      emotion = mapped.emotion;
      label = mapped.label;
      break;
    }
    case 'PostToolUse': {
      toolIncrement = 1;
      const toolCall =
        payload.toolCall || {
          name: payload.toolName || payload.tool_name || '',
          args: payload.toolArgs || payload.args || {}
        };
      const toolName = toolCall.name || '';
      const responseText = extractResponseText(payload);
      const readOrSearch = isReadOrSearchTool(toolName);
      const hasFailure =
        Boolean(payload.error) ||
        /exited with code [1-9]/i.test(responseText) ||
        (!readOrSearch && /\b(failed|error|exception)\b/i.test(responseText));

      if (hasFailure) {
        state = 'blocked';
        emotion = 'blocked';
        label = 'Hiccup! Hit an error';
      } else if (!readOrSearch && /exited with code 0|passed|build complete|0 errors/i.test(responseText)) {
        state = 'ready';
        emotion = 'celebrating';
        label = 'Cheers! Checks passed';
      } else {
        const mapped = mapToolUse(toolCall);
        state = mapped.state;
        emotion = mapped.emotion;
        label = mapped.label;
      }
      break;
    }
    case 'Stop':
      taskIncrement = 1;
      if (payload.error || payload.terminationReason === 'ERROR' || payload.terminationReason === 'error') {
        state = 'blocked';
        emotion = 'error';
        label = 'Turn hiccuped';
      } else if (payload.terminationReason === 'USER_CANCELED') {
        state = 'idle';
        emotion = 'resting';
        label = 'Sipping, paused';
      } else if (payload.fullyIdle === false) {
        state = 'background';
        emotion = 'background';
        label = 'Pouring in background';
      } else {
        state = 'ready';
        emotion = 'completed';
        label = 'Cheers! All done!';
      }
      break;
    default:
      state = 'working';
      emotion = 'thinking';
      label = 'Plotting...';
      break;
  }

  return {
    state,
    emotion,
    label,
    conversationId,
    title,
    ts: Date.now(),
    taskIncrement,
    toolIncrement
  };
}

function readJsonSafe(filePath) {
  try {
    const raw = fs.readFileSync(filePath, 'utf8');
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

function isAutoLaunchEnabled() {
  const cfg = readJsonSafe(CONFIG_FILE);
  if (!cfg || typeof cfg !== 'object') return true;
  if (cfg.Enabled === false || cfg.enabled === false) return false;
  return true;
}

function readBridgeToken() {
  const data = readJsonSafe(BRIDGE_FILE);
  if (data && typeof data.token === 'string' && data.token.length > 0) {
    return data.token;
  }
  return '';
}

function httpRequest(method, endpointPath, headers = {}, bodyStr = null, timeoutMs = 450) {
  return new Promise((resolve) => {
    const target = new URL(endpointPath, BASE_URL);
    const req = http.request(
      {
        hostname: target.hostname,
        port: Number(target.port),
        path: target.pathname,
        method,
        headers,
        timeout: timeoutMs
      },
      (res) => {
        res.resume();
        res.on('end', () => resolve(res.statusCode >= 200 && res.statusCode < 300));
      }
    );
    req.on('timeout', () => {
      req.destroy();
      resolve(false);
    });
    req.on('error', () => resolve(false));
    if (bodyStr !== null) {
      req.write(bodyStr);
    }
    req.end();
  });
}

function checkHealth() {
  return httpRequest('GET', '/health', {}, null, 350);
}

function runScheduledTask() {
  return new Promise((resolve) => {
    execFile(
      'schtasks',
      ['/Run', '/TN', TASK_NAME],
      { timeout: 1200, windowsHide: true },
      (err) => {
        resolve(!err);
      }
    );
  });
}

function spawnFallbackExe() {
  try {
    if (!fs.existsSync(EXE_PATH)) return false;
    const child = spawn(EXE_PATH, [], {
      detached: true,
      stdio: 'ignore',
      windowsHide: true
    });
    child.unref();
    return true;
  } catch {
    return false;
  }
}

function delay(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function isPidAlive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (e) {
    return e?.code !== 'ESRCH';
  }
}

function disableAutoLaunch() {
  try {
    const existing = readJsonSafe(CONFIG_FILE);
    const nextConfig =
      existing && typeof existing === 'object' && !Array.isArray(existing)
        ? { ...existing, Enabled: false }
        : { Enabled: false };
    const json = JSON.stringify(nextConfig);
    fs.mkdirSync(path.dirname(CONFIG_FILE), { recursive: true });
    const tmpPath = `${CONFIG_FILE}.tmp.${process.pid}`;
    try {
      fs.writeFileSync(tmpPath, json, 'utf8');
      fs.renameSync(tmpPath, CONFIG_FILE);
    } catch {
      try {
        fs.unlinkSync(tmpPath);
      } catch {
        // ignore
      }
      fs.writeFileSync(CONFIG_FILE, json, 'utf8');
    }
  } catch {
    // Ignore config update failures to never block hooks.
  }
}

async function ensureCompanionRunning() {
  if (await checkHealth()) return true;
  if (!isAutoLaunchEnabled()) return false;

  const bridge = readJsonSafe(BRIDGE_FILE);
  if (bridge && Number.isInteger(bridge.pid) && bridge.pid > 0 && !isPidAlive(bridge.pid)) {
    try {
      fs.unlinkSync(BRIDGE_FILE);
    } catch {
      // ignore
    }
    disableAutoLaunch();
    return false;
  }

  const taskOk = await runScheduledTask();
  if (!taskOk) {
    spawnFallbackExe();
  }

  for (let i = 0; i < 6; i++) {
    await delay(200);
    if (await checkHealth()) return true;
  }
  return false;
}

async function main() {
  const raw = await readStdin(800);
  let payload = {};
  if (raw && raw.trim()) {
    try {
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed === 'object') payload = parsed;
    } catch {
      payload = {};
    }
  }

  const ev = detectEvent(payload);
  if (ev === 'PostInvocation') return ev;

  const body = mapPayloadToStatus(payload);
  const alive = await ensureCompanionRunning();
  if (alive) {
    const token = readBridgeToken();
    if (token) {
      const jsonBody = JSON.stringify(body);
      await httpRequest(
        'POST',
        '/state',
        {
          'content-type': 'application/json',
          'content-length': Buffer.byteLength(jsonBody, 'utf8'),
          [HEADER_TOKEN]: token
        },
        jsonBody,
        500
      );
    }
  }
  return ev;
}

let detectedEvent = '';
try {
  detectedEvent = await main();
} catch {
  // Never fail or block the Antigravity hook lifecycle
}

process.stdout.write(detectedEvent === 'PreToolUse' ? '{"decision":"allow"}\n' : '{}\n');
process.exit(0);
