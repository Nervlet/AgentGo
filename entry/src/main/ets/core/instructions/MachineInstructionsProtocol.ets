import { localized } from '../../shared/i18n/Localization';
import { MachineInstructionsDocument, MachineInstructionsError, instructionsContentBytes, validateInstructionsRevision } from './MachineInstructionsModels';

export const INSTRUCTIONS_RESPONSE_PREFIX: string = 'AGENTGO_INSTRUCTIONS_V1\t';
export const INSTRUCTIONS_REMOTE_SCRIPT: string = [
  "import sys, os, json, stat, hashlib, tempfile, fcntl, time",
  "LIMIT = 128 * 1024",
  "ENVIRONMENT = sys.argv[1] if len(sys.argv) > 1 else 'stable'",
  "HISHELL = len(sys.argv) > 2 and sys.argv[2] == 'hishell'",
  "SCOPE = '.agentgo-dev' if ENVIRONMENT == 'dev' else '.agentgo'",
  "HOME = '/data/storage/el2/base/files' if HISHELL else os.path.expanduser('~')",
  "PREFIX = 'AGENTGO_INSTRUCTIONS_V1\\t'",
  "class Failure(Exception):",
  "    def __init__(self, code, message):",
  "        self.code, self.message = code, message",
  "",
  "def fail(code, message):",
  "    raise Failure(code, message)",
  "",
  "def revision(data):",
  "    return 'sha256:' + hashlib.sha256(data).hexdigest()",
  "",
  "def identity(value):",
  "    return (value.st_dev, value.st_ino, value.st_size, value.st_mtime_ns, value.st_ctime_ns)",
  "",
  "def snapshot(path):",
  "    try:",
  "        descriptor = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)",
  "    except FileNotFoundError:",
  "        return {'path': path, 'content': '', 'revision': 'missing', 'exists': False}, 0o600",
  "    except OSError as error:",
  "        if os.path.islink(path):",
  "            fail('SYMLINK', 'AGENTS.md is a symbolic link. Edit its target directly.')",
  "        raise error",
  "    try:",
  "        before = os.fstat(descriptor)",
  "        if not stat.S_ISREG(before.st_mode):",
  "            fail('NOT_A_FILE', 'AGENTS.md is not a regular file.')",
  "        if before.st_size > LIMIT:",
  "            fail('TOO_LARGE', 'AGENTS.md must not exceed 128 KiB.')",
  "        data = bytearray()",
  "        while len(data) <= LIMIT:",
  "            chunk = os.read(descriptor, min(16384, LIMIT + 1 - len(data)))",
  "            if not chunk: break",
  "            data.extend(chunk)",
  "        if len(data) > LIMIT:",
  "            fail('TOO_LARGE', 'AGENTS.md must not exceed 128 KiB.')",
  "        try:",
  "            current = os.lstat(path)",
  "        except FileNotFoundError:",
  "            fail('READ_CHANGED', 'File changed while reading. Reload it.')",
  "        if identity(before) != identity(os.fstat(descriptor)) or identity(before) != identity(current):",
  "            fail('READ_CHANGED', 'File changed while reading. Reload it.')",
  "        try:",
  "            content = data.decode('utf-8')",
  "        except UnicodeError:",
  "            fail('INVALID_CONTENT', 'AGENTS.md is not valid UTF-8 text.')",
  "        if '\\x00' in content:",
  "            fail('INVALID_CONTENT', 'AGENTS.md must not contain null characters.')",
  "        return {'path': path, 'content': content, 'revision': revision(data), 'exists': True}, stat.S_IMODE(before.st_mode) & 0o777",
  "    finally:",
  "        os.close(descriptor)",
  "",
  "def machine_directory(create=False):",
  "    home = HOME",
  "    if not os.path.isabs(home) or not os.path.isdir(home):",
  "        fail('INVALID_TARGET', 'SSH user home directory unavailable.')",
  "    directory = home",
  "    parts = (SCOPE, '.pi', 'agent') if HISHELL or ENVIRONMENT == 'dev' else ('.pi', 'agent')",
  "    for part in parts:",
  "        directory = os.path.join(directory, part)",
  "        if create:",
  "            try: os.mkdir(directory, 0o700)",
  "            except FileExistsError: pass",
  "        try:",
  "            info = os.lstat(directory)",
  "        except FileNotFoundError:",
  "            continue",
  "        if not stat.S_ISDIR(info.st_mode):",
  "            fail('INVALID_TARGET', 'Instructions path is not a regular directory. Check the environment.')",
  "    return directory",
  "",
  "def execute(request):",
  "    if 'directory' in request:",
  "        fail('INVALID_TARGET', 'Machine instructions use a fixed path; project directories are not accepted.')",
  "    directory = machine_directory()",
  "    path = os.path.join(directory, 'AGENTS.md')",
  "    if request.get('action') == 'read':",
  "        return snapshot(path)[0]",
  "    if request.get('action') != 'write':",
  "        fail('INVALID_REQUEST', 'Invalid instructions file operation.')",
  "    content, expected = request.get('content'), request.get('expectedRevision')",
  "    if not isinstance(content, str) or '\\x00' in content:",
  "        fail('INVALID_CONTENT', 'Invalid AGENTS.md content.')",
  "    try:",
  "        data = content.encode('utf-8')",
  "    except UnicodeError:",
  "        fail('INVALID_CONTENT', 'AGENTS.md contains invalid Unicode characters.')",
  "    if len(data) > LIMIT:",
  "        fail('TOO_LARGE', 'AGENTS.md must not exceed 128 KiB.')",
  "    if not isinstance(expected, str) or (expected != 'missing' and not (expected.startswith('sha256:') and len(expected) == 71 and all(ch in '0123456789abcdef' for ch in expected[7:]))):",
  "        fail('INVALID_REVISION', 'Read the current AGENTS.md before saving.')",
  "    machine_directory(create=True)",
  "    lock_directory = os.path.join(HOME, SCOPE, 'instructions-locks')",
  "    os.makedirs(lock_directory, mode=0o700, exist_ok=True)",
  "    if os.path.islink(lock_directory) or not os.path.isdir(lock_directory):",
  "        fail('LOCK_FAILED', 'Cannot safely create the instructions file lock.')",
  "    os.chmod(lock_directory, 0o700)",
  "    lock_path = os.path.join(lock_directory, hashlib.sha256(path.encode('utf-8')).hexdigest() + '.lock')",
  "    lock = os.open(lock_path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)",
  "    temporary = None",
  "    try:",
  "        deadline = time.monotonic() + 5",
  "        while True:",
  "            try:",
  "                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)",
  "                break",
  "            except BlockingIOError:",
  "                if time.monotonic() >= deadline: fail('BUSY', 'AGENTS.md is being saved elsewhere. Try again later.')",
  "                time.sleep(0.05)",
  "        current, mode = snapshot(path)",
  "        if current['revision'] != expected:",
  "            fail('CONFLICT', 'AGENTS.md was modified elsewhere. Reload and merge; your draft is preserved.')",
  "        descriptor, temporary = tempfile.mkstemp(prefix='.AGENTS.md.agentgo-', dir=directory)",
  "        try:",
  "            os.fchmod(descriptor, mode)",
  "            position = 0",
  "            while position < len(data):",
  "                written = os.write(descriptor, data[position:])",
  "                if written <= 0: fail('WRITE_FAILED', 'AGENTS.md was not fully written.')",
  "                position += written",
  "            os.fsync(descriptor)",
  "        finally:",
  "            os.close(descriptor)",
  "        # Recheck immediately before the atomic replacement; external editors need not use our lock.",
  "        if snapshot(path)[0]['revision'] != expected:",
  "            fail('CONFLICT', 'AGENTS.md was modified elsewhere. Reload and merge; your draft is preserved.')",
  "        os.replace(temporary, path)",
  "        temporary = None",
  "        return {'path': path, 'content': content, 'revision': revision(data), 'exists': True}",
  "    finally:",
  "        if temporary is not None:",
  "            try: os.unlink(temporary)",
  "            except OSError: pass",
  "        os.close(lock)",
  "",
  "try:",
  "    raw = sys.stdin.buffer.read(1024 * 1024 + 1)",
  "    if len(raw) > 1024 * 1024: fail('TOO_LARGE', 'Instructions file request is too large.')",
  "    request = json.loads(raw)",
  "    if not isinstance(request, dict): fail('INVALID_REQUEST', 'Invalid instructions file request.')",
  "    result = {'document': execute(request)}",
  "except Failure as error:",
  "    result = {'error': {'code': error.code, 'message': error.message}}",
  "except PermissionError:",
  "    result = {'error': {'code': 'PERMISSION_DENIED', 'message': 'Permission denied for the instructions directory or AGENTS.md.'}}",
  "except (ValueError, UnicodeError):",
  "    result = {'error': {'code': 'INVALID_REQUEST', 'message': 'Invalid instructions request or content format.'}}",
  "except OSError:",
  "    result = {'error': {'code': 'IO_FAILED', 'message': 'Remote file operation failed. The original file was not deliberately cleared. Reload to check status.'}}",
  "except Exception:",
  "    result = {'error': {'code': 'IO_FAILED', 'message': 'Remote instructions operation incomplete. Reload to check status.'}}",
  "print(PREFIX + json.dumps(result, ensure_ascii=False, separators=(',', ':')))",
  ""
].join('\n');

interface InstructionsReplyError { code: string; message: string; }
interface InstructionsReply { document?: MachineInstructionsDocument; error?: InstructionsReplyError; }

export function instructionsCommand(environment: string = 'stable', hishell: boolean = false): string {
  if (environment !== 'stable' && environment !== 'dev') throw new Error(localized($r('app.string.settings_core_invalid_machine_instructions_environment_174')));
  return "python3 -c '" + INSTRUCTIONS_REMOTE_SCRIPT.split("'").join("'\\''") + "' " + environment + (hishell ? ' hishell' : '');
}
export function parseInstructionsReply(output: string): MachineInstructionsDocument {
  const lines = output.split('\n').filter((line: string) => line.startsWith(INSTRUCTIONS_RESPONSE_PREFIX));
  if (lines.length !== 1) throw new MachineInstructionsError('INVALID_RESPONSE', localized($r('app.string.settings_core_incomplete_remote_response_reload_agents_md_175')));
  let reply: InstructionsReply;
  try { reply = JSON.parse(lines[0].slice(INSTRUCTIONS_RESPONSE_PREFIX.length)) as InstructionsReply; }
  catch (_) { throw new MachineInstructionsError('INVALID_RESPONSE', localized($r('app.string.settings_core_cannot_parse_remote_response_reload_agents_md_176'))); }
  if (reply?.error && typeof reply.error.code === 'string' && typeof reply.error.message === 'string')
    throw new MachineInstructionsError(reply.error.code.slice(0, 80), instructionsErrorMessage(reply.error.code, reply.error.message));
  const document = reply?.document;
  if (!document || typeof document.path !== 'string' || !document.path.startsWith('/') || !document.path.endsWith('/AGENTS.md') ||
    typeof document.exists !== 'boolean' || typeof document.content !== 'string')
    throw new MachineInstructionsError('INVALID_RESPONSE', localized($r('app.string.settings_core_invalid_remote_instructions_response_177')));
  instructionsContentBytes(document.content); validateInstructionsRevision(document.revision);
  if (document.exists === (document.revision === 'missing') || (!document.exists && document.content !== ''))
    throw new MachineInstructionsError('INVALID_RESPONSE', localized($r('app.string.settings_core_inconsistent_remote_file_state_reload_178')));
  return { path: document.path, content: document.content, revision: document.revision, exists: document.exists };
}

function instructionsErrorMessage(code: string, fallback: string): string {
  switch (code) {
    case 'SYMLINK': return localized($r('app.string.settings_instructions_symlink'));
    case 'NOT_A_FILE': return localized($r('app.string.settings_instructions_not_regular'));
    case 'TOO_LARGE': return localized($r('app.string.settings_instructions_too_large'));
    case 'READ_CHANGED': return localized($r('app.string.settings_instructions_read_changed'));
    case 'INVALID_CONTENT': return localized($r('app.string.settings_instructions_invalid_content'));
    case 'INVALID_TARGET': return localized($r('app.string.settings_instructions_invalid_target'));
    case 'INVALID_REQUEST': return localized($r('app.string.settings_instructions_invalid_request'));
    case 'INVALID_REVISION': return localized($r('app.string.settings_instructions_invalid_revision'));
    case 'LOCK_FAILED': return localized($r('app.string.settings_instructions_lock_failed'));
    case 'BUSY': return localized($r('app.string.settings_instructions_busy'));
    case 'CONFLICT': return localized($r('app.string.settings_instructions_conflict'));
    case 'WRITE_FAILED': return localized($r('app.string.settings_instructions_write_failed'));
    case 'PERMISSION_DENIED': return localized($r('app.string.settings_instructions_denied'));
    case 'IO_FAILED': return localized($r('app.string.settings_instructions_io_failed'));
    default: return fallback.slice(0, 400);
  }
}
