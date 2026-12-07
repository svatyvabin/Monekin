import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Resets the Android IME connection cleanly when moving focus from the
/// numeric amount field to a text field (e.g. transaction title or notes).
///
/// On Android, all Flutter text fields share a single `FlutterView`. Moving
/// directly from `TextInputType.number` to `TextInputType.text` (or refocusing
/// on the very next frame while `hideSoftInputFromWindow` is still running)
/// leaves Flutter's `TextInputPlugin` skipping its `NO_TARGET` `restartInput`
/// reset and delivers `onStartInputView(..., restarting = true)` to the IME.
/// Third-party Chinese IMEs (WeChat, Sogou, Baidu, iFlytek, etc.) can then
/// show their Chinese layout while keeping Pinyin composition disabled (typing
/// raw English letters with no candidate bar).
///
/// Waiting for the numeric soft keyboard to finish hiding and issuing a fresh
/// `TextInput.clearClient` before focusing the text field ensures Android ends
/// the numeric session (`inputType = 0`) and starts a clean text input view
/// (`restarting = false`).
class AmountToTextFocusBridge with WidgetsBindingObserver {
  AmountToTextFocusBridge({
    required this.amountFocusNode,
    required List<FocusNode> textFocusNodes,
    this.hideFallbackTimeout = const Duration(milliseconds: 450),
  }) : _textFocusNodes = textFocusNodes.toSet() {
    amountFocusNode.addListener(_onAmountFocusChanged);
  }

  final FocusNode amountFocusNode;
  final Set<FocusNode> _textFocusNodes;
  final Duration hideFallbackTimeout;

  bool _disposed = false;
  bool _observingMetrics = false;
  bool _observingFocusManager = false;
  bool _inExplicitTransition = false;
  FocusNode? _pendingTarget;
  Timer? _fallbackTimer;

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  bool get _isSoftKeyboardVisible {
    for (final view in WidgetsBinding.instance.platformDispatcher.views) {
      if (view.viewInsets.bottom > 0) return true;
    }
    return false;
  }

  /// Moves focus from [amountFocusNode] to [target] (used by the amount
  /// field's `onEditingComplete` / keyboard Next action).
  void moveFromAmountTo(FocusNode target) {
    if (_disposed) return;

    if (!_isAndroid) {
      target.requestFocus();
      return;
    }

    _inExplicitTransition = true;
    try {
      _startCleanTransition(target);
    } finally {
      _inExplicitTransition = false;
    }
  }

  void _onAmountFocusChanged() {
    if (_disposed || _inExplicitTransition || !_isAndroid) return;
    if (amountFocusNode.hasFocus) {
      _cancelPending();
      return;
    }

    final next = FocusManager.instance.primaryFocus;
    if (next == null || !_textFocusNodes.contains(next)) return;

    // If the soft keyboard is already hidden, Flutter's clearTextInputClient
    // already restarted the IME with NO_TARGET, so no bounce is needed.
    if (!_isSoftKeyboardVisible) return;

    // Prevent the target EditableText from opening a stale TextInputConnection
    // in this same focus pass before the numeric keyboard finishes closing.
    next.consumeKeyboardToken();
    _startCleanTransition(next);
  }

  void _startCleanTransition(FocusNode target) {
    _cancelPending();
    _pendingTarget = target;

    final hadKeyboard = _isSoftKeyboardVisible;
    FocusManager.instance.primaryFocus?.unfocus();

    if (!hadKeyboard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || _pendingTarget != target) return;
        unawaited(_resetAndFocus(target));
      });
      return;
    }

    _attachObservers();
    _fallbackTimer = Timer(hideFallbackTimeout, () {
      if (_disposed || _pendingTarget != target) return;
      _detachObservers();
      unawaited(_resetAndFocus(target));
    });
  }

  void _attachObservers() {
    if (!_observingMetrics) {
      WidgetsBinding.instance.addObserver(this);
      _observingMetrics = true;
    }
    if (!_observingFocusManager) {
      FocusManager.instance.addListener(_onGlobalFocusChanged);
      _observingFocusManager = true;
    }
  }

  void _detachObservers() {
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    if (_observingMetrics) {
      WidgetsBinding.instance.removeObserver(this);
      _observingMetrics = false;
    }
    if (_observingFocusManager) {
      FocusManager.instance.removeListener(_onGlobalFocusChanged);
      _observingFocusManager = false;
    }
  }

  void _onGlobalFocusChanged() {
    final target = _pendingTarget;
    if (_disposed || target == null) return;

    final primary = FocusManager.instance.primaryFocus;
    // Cancel if the user explicitly focused another field while waiting for
    // the numeric keyboard to hide.
    if (primary != null && primary != target && primary is! FocusScopeNode) {
      _cancelPending();
    }
  }

  @override
  void didChangeMetrics() {
    final target = _pendingTarget;
    if (_disposed || target == null) return;
    if (_isSoftKeyboardVisible) return;

    _detachObservers();
    unawaited(_resetAndFocus(target));
  }

  Future<void> _resetAndFocus(FocusNode target) async {
    try {
      // Now that the IME is hidden (!insets.isVisible(ime)), Android's
      // TextInputPlugin.clearTextInputClient calls restartInput(mView) with
      // NO_TARGET, resetting the IME's EditorInfo to inputType = 0.
      await SystemChannels.textInput.invokeMethod<void>(
        'TextInput.clearClient',
      );
    } catch (_) {
      // Ignore channel errors in non-platform/test environments.
    }

    if (_disposed || _pendingTarget != target) return;
    _pendingTarget = null;
    target.requestFocus();
  }

  void _cancelPending() {
    _pendingTarget = null;
    _detachObservers();
  }

  void dispose() {
    _disposed = true;
    _cancelPending();
    amountFocusNode.removeListener(_onAmountFocusChanged);
  }
}
