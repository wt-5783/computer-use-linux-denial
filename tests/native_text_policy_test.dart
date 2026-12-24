import '../native_plugin/lib/text_policy.dart';

void main() {
  var passed = 0;
  Map<String, dynamic> request() => {
    'id': 7,
    'focus_revision': 2,
    'activation_serial': 5,
    'content_hint': 0,
    'content_purpose': 13,
    'request_id': '00000000-0000-4000-8000-000000000001',
    'text': '中文 Ω 🙂',
  };
  Map<String, Object?> state() => {
    'locked': false,
    'overlay': false,
    'focused_window_id': 7,
    'activation_revision': 2,
    'text_input': <String, Object?>{
      'active': true,
      'legacy': false,
      'activation_serial': 5,
      'content_hint': 0,
      'content_purpose': 13,
    },
  };
  void reject(
    String name,
    void Function(Map<String, dynamic>, Map<String, Object?>) change,
  ) {
    final r = request(), s = state();
    change(r, s);
    var refused = false;
    try {
      validateNativeTextRequest(r, s);
    } catch (_) {
      refused = true;
    }
    if (!refused) throw StateError('Not refused: $name');
    passed++;
  }

  final valid = validateNativeTextRequest(request(), state());
  if (valid.text != '中文 Ω 🙂' || valid.windowId != 7)
    throw StateError('valid request');
  passed++;
  reject('locked', (_, s) => s['locked'] = true);
  reject('overlay', (_, s) => s['overlay'] = true);
  reject('different focus', (_, s) => s['focused_window_id'] = 8);
  reject('changed focus revision', (_, s) => s['activation_revision'] = 3);
  reject('missing endpoint', (_, s) => s['text_input'] = null);
  reject(
    'inactive endpoint',
    (_, s) => (s['text_input'] as Map)['active'] = false,
  );
  reject(
    'legacy endpoint',
    (_, s) => (s['text_input'] as Map)['legacy'] = true,
  );
  reject(
    'changed editor purpose',
    (_, s) => (s['text_input'] as Map)['content_purpose'] = 0,
  );
  reject(
    'changed serial',
    (_, s) => (s['text_input'] as Map)['activation_serial'] = 6,
  );
  reject('password', (_, s) => (s['text_input'] as Map)['content_purpose'] = 8);
  reject('PIN', (_, s) => (s['text_input'] as Map)['content_purpose'] = 9);
  reject(
    'hidden text',
    (_, s) => (s['text_input'] as Map)['content_hint'] = 64,
  );
  reject(
    'sensitive text',
    (_, s) => (s['text_input'] as Map)['content_hint'] = 128,
  );
  reject('no request identity', (r, _) => r.remove('request_id'));
  reject('empty', (r, _) => r['text'] = '');
  reject('NUL', (r, _) => r['text'] = '中文\x00');
  reject('escape', (r, _) => r['text'] = '中文\x1b');
  reject('ASCII branch', (r, _) => r['text'] = 'ascii');
  reject('oversized bytes', (r, _) => r['text'] = '中' * 44000);
  reject('UTF-8 bytes over SDK 4096', (r, _) => r['text'] = '汉' * 1366);
  validateNativeTextRequest(request()..['text'] = '汉' * 1365, state());
  passed++;
  final r = request()..['text'] = '第一行\n第二行\tΩ';
  validateNativeTextRequest(r, state());
  passed++;
  print('$passed native text policy checks passed');
}
