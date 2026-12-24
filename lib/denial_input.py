"""Scoped wtype compatibility for computer-use-linux on Denial.

Denial deliberately restricts virtual-keyboard to its active input method.
Never weaken that policy or treat wtype's zero exit code as input delivery.
No clipboard is read or changed; text never appears in subprocess arguments.
"""
from pathlib import Path
import os
import re
import subprocess
import time
from contextlib import contextmanager


def is_mcp_caller(parent=None, desktop=None, home=None):
    desktop = os.environ.get('XDG_CURRENT_DESKTOP', '') if desktop is None else desktop
    if 'denial' not in desktop.lower().split(':'):
        return False
    home = Path.home() if home is None else Path(home)
    try:
        parent = os.readlink(f'/proc/{os.getppid()}/exe') if parent is None else parent
        deleted = parent.endswith(' (deleted)')
        parent = parent.removesuffix(' (deleted)')
        if parent == '/usr/bin/computer-use-linux':
            return True
        for base in ('.local/lib/node_modules', '.pi/agent/npm/node_modules'):
            scope = home / base / '@agent-sh'
            for arch in ('arm64', 'x64'):
                tail = f'npm/bin/computer-use-linux-linux-{arch}'
                if parent == str(scope / 'computer-use-linux' / tail):
                    return True
                # npm atomically retires an in-use old package under this name.
                pattern = re.escape(str(scope)) + r'/\.computer-use-linux-[A-Za-z0-9_-]+/' + re.escape(tail)
                if deleted and re.fullmatch(pattern, parent):
                    return True
        return False
    except OSError:
        return False


def parse_text(args, stream):
    if args == ['-']:
        raw = stream.read(131072)
        if len(raw) > 131071:
            raise ValueError('text exceeds the upstream 131071-byte limit')
        text = raw.decode('utf-8', errors='strict')
    elif len(args) == 2 and args[0] == '--':
        text = args[1]
    else:
        raise ValueError('unsupported wtype arguments; only literal stdin text is adapted')
    if '\x00' in text or len(text.encode('utf-8')) > 131071:
        raise ValueError('NUL or oversized text refused')
    return text


def replacement(before, caret, selections, text):
    if len(selections) > 1:
        raise ValueError('multiple text selections cannot be replaced safely')
    start, end = selections[0] if selections else (caret, caret)
    if not 0 <= start <= end <= len(before):
        raise ValueError('invalid text selection or caret')
    return before[:start] + text + before[end:], start + len(text)


def focused_native():
    from denial_bridge import native_state, native_focused_id, ensure_input_allowed
    ensure_input_allowed()
    state = native_state()
    if not state or state['locked'] or state['overlay']:
        raise RuntimeError('native session focus unavailable, locked, or captured by shell')
    wid = native_focused_id(state)
    window = next((w for w in state['windows'] if w['id'] == wid), None)
    if window is None:
        raise RuntimeError('no verified focused native window')
    return window


def find_editable(window):
    import gi
    gi.require_version('Atspi', '2.0')
    from gi.repository import Atspi
    Atspi.set_timeout(350, 1000)
    desktop = Atspi.get_desktop(0)
    deadline = time.monotonic() + 1.5
    matches = []
    examined = 0
    for app in desktop:
        for frame in app:
            if time.monotonic() > deadline:
                raise RuntimeError('focus accessibility probe timed out; no input sent')
            if frame.get_name() != window['title'] or not frame.get_state_set().contains(Atspi.StateType.ACTIVE):
                continue
            stack = [frame]
            while stack:
                node = stack.pop()
                examined += 1
                if examined > 1000 or time.monotonic() > deadline:
                    raise RuntimeError('focus accessibility probe incomplete; no input sent')
                states = node.get_state_set()
                if states.contains(Atspi.StateType.FOCUSED):
                    if node.get_role() == Atspi.Role.PASSWORD_TEXT:
                        raise RuntimeError('password field refused by Denial text adapter')
                    if states.contains(Atspi.StateType.EDITABLE) and node.get_editable_text_iface():
                        matches.append(node)
                stack.extend(node.get_child_at_index(i) for i in range(node.get_child_count()) if node.get_child_at_index(i) is not None)
    if len(matches) > 1:
        raise RuntimeError('ambiguous focused editable fields; no input sent')
    return matches[0] if matches else None


def text_interface(field):
    # Accessible.get_text() shadows Text.get_text(start,end) in PyGObject.
    # Call the interface methods explicitly rather than the ambiguous proxy.
    from gi.repository import Atspi
    from types import SimpleNamespace
    return SimpleNamespace(
        get_text=lambda start, end: Atspi.Text.get_text(field, start, end),
        get_n_selections=lambda: Atspi.Text.get_n_selections(field),
        get_selection=lambda i: Atspi.Text.get_selection(field, i),
        get_caret_offset=lambda: Atspi.Text.get_caret_offset(field),
        set_caret_offset=lambda offset: Atspi.Text.set_caret_offset(field, offset),
    )


def ime_status():
    result = subprocess.run(['/usr/bin/fcitx5-remote'], check=True, capture_output=True, timeout=2)
    value = result.stdout.strip()
    if value not in (b'0', b'1', b'2'):
        raise RuntimeError('input-method state could not be verified')
    return int(value)


@contextmanager
def literal_keyboard_mode():
    # Physical US keys otherwise go through Rime/Pinyin and corrupt even ASCII.
    active = ime_status() == 2
    try:
        if active:
            subprocess.run(['/usr/bin/fcitx5-remote', '-c'], check=True, timeout=2)
            if ime_status() != 1:
                raise RuntimeError('could not deactivate IME before literal keyboard input')
        yield
    finally:
        if active:
            subprocess.run(['/usr/bin/fcitx5-remote', '-o'], check=True, timeout=2)
            if ime_status() != 2:
                raise RuntimeError('input dispatched but previous IME mode was not restored; do not replay')


def validate_native_text_state(state, window_id):
    if not state or state.get('locked') is not False or state.get('overlay') is not False:
        raise RuntimeError('native text-input session unavailable or blocked; no text sent')
    if state.get('focused_window_id') != window_id:
        raise RuntimeError('native text-input focus changed; no text sent')
    editor = state.get('text_input')
    if not isinstance(editor, dict) or editor.get('active') is not True or editor.get('legacy') is not False:
        raise RuntimeError('no active native text-input endpoint; no text sent')
    hint, purpose = editor.get('content_hint'), editor.get('content_purpose')
    if not isinstance(hint, int) or not isinstance(purpose, int) or hint & 0xc0 or purpose in (8, 9):
        raise RuntimeError('sensitive native text-input endpoint refused; no text sent')
    serial = editor.get('activation_serial')
    if not isinstance(serial, int) or serial <= 0:
        raise RuntimeError('native text-input activation is unverified; no text sent')
    return editor


def send_native_text(text, window):
    from denial_bridge import native_state, native_call
    import uuid
    # All validation is before dispatch. A failed call is never replayed through
    # AT-SPI, clipboard, or raw keyboard: the outcome could already have landed.
    state = native_state()
    editor = validate_native_text_state(state, window['id'])
    if any(ord(c) < 32 and c not in '\t\n' or ord(c) == 127 for c in text):
        raise RuntimeError('native Unicode input refuses control characters; no text sent')
    if len(text.encode('utf-8')) > 4096:
        raise RuntimeError('native Unicode input exceeds the SDK 4096-byte per-call limit; no text sent')
    token = str(uuid.uuid4())
    reply = native_call('type_text', id=window['id'], text=text,
                        focus_revision=state['activation_revision'],
                        activation_serial=editor['activation_serial'],
                        content_hint=editor['content_hint'], content_purpose=editor['content_purpose'],
                        request_id=token)
    receipt = reply.get('text_delivery', {})
    if receipt.get('request_id') != token or receipt.get('window_id') != window['id'] or receipt.get('dispatched') is not True:
        raise RuntimeError('native Unicode input receipt unverified; do not replay; re-observe target')
    return 'Unicode dispatched through Denial native text-input; clipboard untouched; re-observe target contents'


def send_text(text):
    window = focused_native()
    field = find_editable(window)
    if field is not None:
        iface = text_interface(field)
        before = iface.get_text(0, -1)
        if len(before) > 1048576:
            raise RuntimeError('editable field is too large to verify safely')
        selections = []
        for i in range(iface.get_n_selections()):
            selected = iface.get_selection(i)
            selections.append((selected.start_offset, selected.end_offset))
        expected, caret = replacement(before, iface.get_caret_offset(), selections, text)
        if focused_native()['id'] != window['id'] or iface.get_text(0, -1) != before:
            raise RuntimeError('focus or content changed before insertion; no input sent')
        editable = field.get_editable_text_iface()
        ok = editable.set_text_contents(expected)
        if not ok or iface.get_text(0, -1) != expected:
            raise RuntimeError('AT-SPI text write was not verified; do not replay; re-observe field')
        iface.set_caret_offset(caret)
        return 'AT-SPI text insertion verified by exact readback'
    if any(not (' ' <= ch <= '~' or ch in '\t\n') for ch in text):
        return send_native_text(text, window)
    if focused_native()['id'] != window['id']:
        raise RuntimeError('focus changed before keyboard dispatch; no input sent')
    with literal_keyboard_mode():
        if focused_native()['id'] != window['id']:
            raise RuntimeError('focus changed while selecting literal input mode; no text sent')
        subprocess.run(['/usr/bin/ydotool', 'type', '--file', '-'], input=text.encode(), check=True,
                       timeout=min(45, 10 + len(text) * .06), stdout=subprocess.DEVNULL)
        time.sleep(.08)
    return 'ASCII dispatched via ydotool with IME mode restored; field contents must be re-observed'
