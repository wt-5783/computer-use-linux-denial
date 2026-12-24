/// Policy for the opt-in, same-user native Unicode input endpoint.
/// No platform imports: this exact policy is tested without a Flutter engine.
library;

import 'dart:convert';

final class NativeTextRequest {
  const NativeTextRequest(this.text, this.requestId, this.windowId);
  final String text;
  final String requestId;
  final int windowId;
}

NativeTextRequest validateNativeTextRequest(
  Map<String, dynamic> request,
  Map<String, Object?> state,
) {
  if (state['locked'] != false || state['overlay'] != false) {
    throw StateError('Session is locked or shell captures input');
  }
  final id = request['id'];
  if (id is! int || id <= 0 || state['focused_window_id'] != id) {
    throw StateError('Requested window is not the verified native focus');
  }
  if (request['focus_revision'] != state['activation_revision']) {
    throw StateError('Focus revision changed; refresh state before input');
  }
  final endpoint = state['text_input'];
  // The public SDK reports one global seat endpoint, not a window-owned
  // resource. Bind the operation to the separately verified window/focus
  // revision above; never invent an endpoint window id from stream ordering.
  if (endpoint is! Map ||
      endpoint['active'] != true ||
      endpoint['legacy'] != false) {
    throw StateError('No active native text-input editor');
  }
  final serial = request['activation_serial'];
  if (serial is! int ||
      serial <= 0 ||
      endpoint['activation_serial'] != serial) {
    throw StateError('Text endpoint changed; refresh state before input');
  }
  final hint = endpoint['content_hint'];
  final purpose = endpoint['content_purpose'];
  if (hint is! int ||
      purpose is! int ||
      (hint & 0xc0) != 0 ||
      purpose == 8 ||
      purpose == 9) {
    throw StateError('Sensitive, hidden, password or PIN editor refused');
  }
  if (request['content_hint'] != hint ||
      request['content_purpose'] != purpose) {
    throw StateError('Editor content type changed; refresh state before input');
  }
  final nonce = request['request_id'];
  if (nonce is! String || !RegExp(r'^[A-Za-z0-9-]{16,80}$').hasMatch(nonce)) {
    throw ArgumentError('Missing or invalid one-use text request identity');
  }
  final text = request['text'];
  if (text is! String || text.isEmpty || utf8.encode(text).length > 4096) {
    throw ArgumentError('Empty or oversized text refused');
  }
  if (text.runes.any((c) => (c < 32 && c != 9 && c != 10) || c == 127)) {
    throw ArgumentError('Control characters other than tab/newline refused');
  }
  // The public shell-keyboard API routes ASCII via physical keys. This endpoint
  // is deliberately Unicode-only, selecting its native text commit branch.
  if (!text.runes.any((c) => c > 127)) {
    throw ArgumentError('Use the existing literal keyboard route for ASCII');
  }
  return NativeTextRequest(text, nonce, id);
}
