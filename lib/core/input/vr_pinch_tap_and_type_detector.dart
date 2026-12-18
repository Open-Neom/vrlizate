import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart' as vm;

import 'controller_state.dart' show ControllerHand;
import 'vr_vmudra_engine.dart'
    show VrDigitCurlState, VrHandMudraSignature, VrThumbContactChannel;
import 'vr_pinch_aim_history.dart';

/// Opposable fingers tracked against the thumb tip (MediaPipe landmark `4`) for
/// **Pinch Tap**, **Pinch Drag / Glide**, and **Pinch Type** interaction.
enum VrPinchFinger {
  /// Thumb (`4`) ↔ Index fingertip (`8`): primary click, tap, or Wordsphere glide.
  indexFinger(
    tipLandmarkIndex: 8,
    mcpLandmarkIndex: 5,
    wireName: 'index',
    labelEs: 'Índice',
  ),

  /// Thumb (`4`) ↔ Middle fingertip (`12`): confirm / space / PinchType column.
  middleFinger(
    tipLandmarkIndex: 12,
    mcpLandmarkIndex: 9,
    wireName: 'middle',
    labelEs: 'Medio',
  ),

  /// Thumb (`4`) ↔ Ring fingertip (`16`): cancel / delete word / PinchType column.
  ringFinger(
    tipLandmarkIndex: 16,
    mcpLandmarkIndex: 13,
    wireName: 'ring',
    labelEs: 'Anular',
  ),

  /// Thumb (`4`) ↔ Pinky fingertip (`20`): symbols / submit / PinchType column.
  pinkyFinger(
    tipLandmarkIndex: 20,
    mcpLandmarkIndex: 17,
    wireName: 'pinky',
    labelEs: 'Meñique',
  );

  const VrPinchFinger({
    required this.tipLandmarkIndex,
    required this.mcpLandmarkIndex,
    required this.wireName,
    required this.labelEs,
  });

  /// MediaPipe 21-point hand landmark index for this fingertip.
  final int tipLandmarkIndex;

  /// MediaPipe 21-point hand landmark index for this finger's MCP knuckle.
  final int mcpLandmarkIndex;

  /// Compact wire identifier (`'index'`, `'middle'`, `'ring'`, `'pinky'`).
  final String wireName;

  final String labelEs;

  /// Corresponding vMudra thumb contact channel.
  VrThumbContactChannel get thumbContactChannel => switch (this) {
    VrPinchFinger.indexFinger => VrThumbContactChannel.indexTip,
    VrPinchFinger.middleFinger => VrThumbContactChannel.middleTip,
    VrPinchFinger.ringFinger => VrThumbContactChannel.ringTip,
    VrPinchFinger.pinkyFinger => VrThumbContactChannel.littleTip,
  };

  /// Parses a wire/payload finger name (`'index'`, `'middle'`, `'ring'`, `'pinky'`,
  /// or enum `.name`).
  static VrPinchFinger? tryParse(Object? raw) {
    if (raw is VrPinchFinger) return raw;
    if (raw is! String) return null;
    final lower = raw.toLowerCase();
    for (final value in values) {
      if (value.wireName == lower || value.name.toLowerCase() == lower) {
        return value;
      }
    }
    return null;
  }
}

/// High-level semantic phase classified by [VrPinchTapAndTypeDetector].
enum VrPinchGestureKind {
  /// Quick thumb-to-finger tap (`< tapMaxDurationSeconds` & low motion).
  tap,

  /// Two consecutive quick taps on the same finger within `doubleTapWindowSeconds`.
  doubleTap,

  /// Sustained pinch transitioned into an active drag / Wordsphere trace.
  dragStart,

  /// Continuous pose sample emitted while a pinch drag is held.
  dragUpdate,

  /// Pinch released after a [dragStart] (commits a Wordsphere stroke / ends drag).
  dragEnd,

  /// Continuous charging progress (`0..1`) while holding a stationary pinch
  /// (Single Pinch on Hold = in-hand Menu; Double Pinch on Hold = Back/Exit).
  holdProgress,

  /// Triggered once when a stationary Single Pinch Hold or Double Pinch Hold
  /// reaches 100% (`holdCommitDurationSeconds`).
  holdCommit;

  static VrPinchGestureKind? tryParse(Object? raw) {
    if (raw is VrPinchGestureKind) return raw;
    if (raw is! String) return null;
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return null;
  }
}

/// 21-point 3D hand landmark skeleton matching Google MediaPipe `HandLandmarker`
/// (`BlazeHand`) topology (`0 = wrist`, `4 = thumbTip`, `8/12/16/20 = fingertips`).
///
/// Pinch strength is normalized by the instantaneous palm length
/// `‖wrist(0) − middleMCP(9)‖` so thresholds remain scale-invariant across hand
/// distances from `25 cm` to `120 cm` without requiring metric depth.
class VrHandLandmarks21 {
  VrHandLandmarks21({
    required this.hand,
    required List<vm.Vector3> landmarks,
    List<vm.Vector3>? worldLandmarks,
    this.confidence = 1.0,
    this.timestampMicros = 0,
    this.measuredPalmDepthMeters,
    this.measuredPinchDepthMeters,
  }) : assert(landmarks.length == 21, 'MediaPipe hand requires 21 landmarks'),
       landmarks = List<vm.Vector3>.unmodifiable(
         landmarks.map((p) => p.clone()),
       ),
       worldLandmarks = worldLandmarks != null && worldLandmarks.length == 21
           ? List<vm.Vector3>.unmodifiable(worldLandmarks.map((p) => p.clone()))
           : null;

  static const int wristIndex = 0;
  static const int thumbTipIndex = 4;
  static const int indexMcpIndex = 5;
  static const int indexTipIndex = 8;
  static const int middleMcpIndex = 9;
  static const int middleTipIndex = 12;
  static const int ringMcpIndex = 13;
  static const int ringTipIndex = 16;
  static const int pinkyMcpIndex = 17;
  static const int pinkyTipIndex = 20;

  /// Normalized thumb-to-finger ratio (`distance / palmScale`) below which the
  /// finger is considered fully pinched (`strength = 1.0`).
  static const double fullPinchRatio = 0.22;

  /// Normalized thumb-to-finger ratio above which pinch strength falls to `0.0`.
  static const double openPinchRatio = 0.68;

  final ControllerHand hand;

  /// Normalized image-space 3D landmarks (`x, y` in `0..1`, `z` relative to wrist).
  final List<vm.Vector3> landmarks;

  /// Optional metric world-space landmarks in meters centered at palm origin.
  final List<vm.Vector3>? worldLandmarks;

  final double confidence;
  final int timestampMicros;

  /// Optional per-hand metric palm distance (meters) sampled directly from the
  /// ARCore 16-bit depth image at `wrist(0)` / `middleMCP(9)` in the same frame.
  final double? measuredPalmDepthMeters;

  /// Optional per-hand metric pinch midpoint distance (meters) sampled from the
  /// ARCore 16-bit depth image at `(thumbTip(4) + indexTip(8)) / 2`.
  final double? measuredPinchDepthMeters;

  static List<vm.Vector3>? _parseNativePoints(Object? points) {
    final result = <vm.Vector3>[];
    if (points is Float32List) {
      if (points.length != 21 * 3) return null;
      for (var i = 0; i < points.length; i += 3) {
        final x = points[i], y = points[i + 1], z = points[i + 2];
        if (!x.isFinite || !y.isFinite || !z.isFinite) return null;
        result.add(vm.Vector3(x, y, z));
      }
      return result;
    }
    // Older plugins and the depth-enriched ARCore path send coordinate maps.
    if (points is! List || points.length != 21) return null;
    for (final point in points) {
      if (point is! Map) return null;
      final x = point['x'], y = point['y'], z = point['z'];
      if (x is! num || y is! num || z is! num) return null;
      if (!x.isFinite || !y.isFinite || !z.isFinite) return null;
      result.add(vm.Vector3(x.toDouble(), y.toDouble(), z.toDouble()));
    }
    return result;
  }

  /// Parses a native MediaPipe plugin hand map (`handedness`, `score`, `landmarks`,
  /// optional `worldLandmarks`). Returns `null` if malformed.
  static VrHandLandmarks21? fromNativeMap(
    Map<dynamic, dynamic> map, {
    int timestampMicros = 0,
  }) {
    final parsed = _parseNativePoints(map['landmarks']);
    if (parsed == null) return null;
    final parsedWorld = _parseNativePoints(map['worldLandmarks']);

    final rawHand = (map['handedness'] ?? 'right').toString().toLowerCase();
    final hand = rawHand == 'left' ? ControllerHand.left : ControllerHand.right;
    final rawScore = map['score'];
    final score = rawScore is num && rawScore.isFinite
        ? rawScore.toDouble().clamp(0.0, 1.0)
        : 0.85;

    double? parseValidDepth(Object? raw) {
      if (raw is! num || !raw.isFinite) return null;
      final d = raw.toDouble();
      return (d >= 0.16 && d <= 2.20) ? d : null;
    }

    return VrHandLandmarks21(
      hand: hand,
      landmarks: parsed,
      worldLandmarks: parsedWorld,
      confidence: score,
      timestampMicros: timestampMicros,
      measuredPalmDepthMeters: parseValidDepth(map['arCorePalmDepthMeters']),
      measuredPinchDepthMeters: parseValidDepth(map['arCorePinchDepthMeters']),
    );
  }

  /// Scale-invariant palm baseline `‖wrist(0) − middleMCP(9)‖`.
  double get palmScale {
    final pts = worldLandmarks ?? landmarks;
    final d = (pts[middleMcpIndex] - pts[wristIndex]).length;
    return d.isFinite ? math.max(d, 0.025) : 0.10;
  }

  /// Scale-invariant Euclidean ratio `‖thumbTip(4) − tip(finger)‖ / palmScale`.
  double normalizedPinchRatio(VrPinchFinger finger) {
    final pts = worldLandmarks ?? landmarks;
    final dist = (pts[thumbTipIndex] - pts[finger.tipLandmarkIndex]).length;
    return (dist / palmScale).clamp(0.0, 4.0);
  }

  /// Normalized continuous pinch strength (`0.0` open .. `1.0` firmly pinched).
  double pinchStrengthFor(VrPinchFinger finger) {
    final ratio = normalizedPinchRatio(finger);
    return ((openPinchRatio - ratio) / (openPinchRatio - fullPinchRatio)).clamp(
      0.0,
      1.0,
    );
  }

  /// Map of continuous pinch strengths (`0..1`) for all 4 opposable fingers.
  Map<VrPinchFinger, double> get allPinchStrengths => <VrPinchFinger, double>{
    for (final f in VrPinchFinger.values) f: pinchStrengthFor(f),
  };

  /// Finger with the highest instantaneous pinch strength.
  VrPinchFinger get dominantPinchFinger {
    var best = VrPinchFinger.indexFinger;
    var bestVal = -1.0;
    for (final f in VrPinchFinger.values) {
      final s = pinchStrengthFor(f);
      if (s > bestVal) {
        bestVal = s;
        best = f;
      }
    }
    return best;
  }

  /// Maximum pinch strength across all 4 opposable fingers (`0..1`).
  double get maxPinchStrength => pinchStrengthFor(dominantPinchFinger);

  /// Normalized `(u, v)` palm center (average of wrist + index/middle/pinky MCP).
  vm.Vector2 get palmCenterUv {
    final w = landmarks[wristIndex];
    final i = landmarks[indexMcpIndex];
    final m = landmarks[middleMcpIndex];
    final p = landmarks[pinkyMcpIndex];
    return vm.Vector2(
      ((w.x + i.x + m.x + p.x) * 0.25).clamp(0.0, 1.0),
      ((w.y + i.y + m.y + p.y) * 0.25).clamp(0.0, 1.0),
    );
  }

  /// Normalized `(u, v)` midpoint between thumb tip (`4`) and [finger] tip.
  vm.Vector2 pinchMidpointUv([
    VrPinchFinger finger = VrPinchFinger.indexFinger,
  ]) {
    final t = landmarks[thumbTipIndex];
    final f = landmarks[finger.tipLandmarkIndex];
    return vm.Vector2(
      ((t.x + f.x) * 0.5).clamp(0.0, 1.0),
      ((t.y + f.y) * 0.5).clamp(0.0, 1.0),
    );
  }

  /// Whether the hand appears held up in the active interaction zone (`v < 0.78`).
  bool get isRaised => palmCenterUv.y < 0.78;

  /// Converts this 21-point hand directly into a [VrHandMudraSignature] for
  /// `VrVMudraEngine` fusion.
  VrHandMudraSignature toMudraSignature({double? depthMeters}) {
    final pts = worldLandmarks ?? landmarks;
    final scale = palmScale;
    VrDigitCurlState curlFor(int mcp, int tip) {
      final reach = (pts[tip] - pts[wristIndex]).length / scale;
      final mcpToTip = (pts[tip] - pts[mcp]).length / scale;
      if (reach >= 1.55 && mcpToTip >= 0.65) return VrDigitCurlState.extended;
      if (reach <= 1.05) return VrDigitCurlState.folded;
      return VrDigitCurlState.arched;
    }

    final bestFinger = dominantPinchFinger;
    final bestStrength = pinchStrengthFor(bestFinger);
    final contact = bestStrength >= 0.72
        ? bestFinger.thumbContactChannel
        : VrThumbContactChannel.none;

    return VrHandMudraSignature(
      hand: hand,
      thumb: curlFor(2, thumbTipIndex),
      index: curlFor(indexMcpIndex, indexTipIndex),
      middle: curlFor(middleMcpIndex, middleTipIndex),
      ring: curlFor(ringMcpIndex, ringTipIndex),
      little: curlFor(pinkyMcpIndex, pinkyTipIndex),
      thumbContact: contact,
      depthMeters: depthMeters ?? 0.48,
    );
  }
}

/// Semantic pinch event emitted by [VrPinchTapAndTypeDetector].
class VrPinchEvent {
  const VrPinchEvent({
    required this.hand,
    required this.finger,
    required this.kind,
    required this.strength,
    required this.durationSeconds,
    required this.aimX,
    required this.aimY,
    required this.timestampSeconds,
    this.holdProgress = 0.0,
    this.isDoublePinchHold = false,
  });

  final ControllerHand hand;
  final VrPinchFinger finger;
  final VrPinchGestureKind kind;
  final double strength;
  final double durationSeconds;
  final double aimX;
  final double aimY;
  final double timestampSeconds;

  /// Normalized `0..1` charging progress for [VrPinchGestureKind.holdProgress]
  /// and `1.0` for [VrPinchGestureKind.holdCommit].
  final double holdProgress;

  /// `true` when this hold event belongs to a **Double Pinch on Hold**
  /// (tap + immediately pinch & hold → Back/Exit); `false` for a **Single Pinch
  /// on Hold** (in-hand Menu charging → summon).
  final bool isDoublePinchHold;

  bool get isTapLike =>
      kind == VrPinchGestureKind.tap || kind == VrPinchGestureKind.doubleTap;

  bool get isHoldLike =>
      kind == VrPinchGestureKind.holdProgress ||
      kind == VrPinchGestureKind.holdCommit;

  bool get isActiveEvent => kind != VrPinchGestureKind.dragEnd;

  /// Serializes into a `VrInputEvent(type: VrInputType.pinch)` payload map.
  Map<String, dynamic> toEventPayload() => <String, dynamic>{
    'hand': hand.name,
    'finger': finger.wireName,
    'gesture': kind.name,
    'strength': strength,
    'durationSec': durationSeconds,
    'laserX': aimX,
    'laserY': aimY,
    'relativeToHead': true,
    if (holdProgress > 0.0) 'holdProgress': holdProgress,
    if (isDoublePinchHold) 'isDoublePinchHold': true,
  };

  /// Parses a [VrPinchEvent] back out of a `VrInputEvent.data` map.
  static VrPinchEvent? fromEventPayload(
    Map<String, dynamic>? data, {
    double timestampSeconds = 0.0,
  }) {
    if (data == null) return null;
    final finger = VrPinchFinger.tryParse(data['finger']);
    final kind = VrPinchGestureKind.tryParse(data['gesture']);
    if (finger == null || kind == null) return null;
    final rawHand = (data['hand'] ?? 'right').toString().toLowerCase();
    final hand = rawHand == 'left' ? ControllerHand.left : ControllerHand.right;
    final strength = (data['strength'] as num?)?.toDouble() ?? 1.0;
    final duration = (data['durationSec'] as num?)?.toDouble() ?? 0.0;
    final aimX = (data['laserX'] as num?)?.toDouble() ?? 0.0;
    final aimY = (data['laserY'] as num?)?.toDouble() ?? 0.0;
    final holdProgress = (data['holdProgress'] as num?)?.toDouble() ?? 0.0;
    final isDoublePinchHold = data['isDoublePinchHold'] == true;
    return VrPinchEvent(
      hand: hand,
      finger: finger,
      kind: kind,
      strength: strength,
      durationSeconds: duration,
      aimX: aimX,
      aimY: aimY,
      timestampSeconds: timestampSeconds,
      holdProgress: holdProgress,
      isDoublePinchHold: isDoublePinchHold,
    );
  }
}

class _PerHandPinchState {
  _PerHandPinchState({
    required this.closeStrength,
    required this.openStrength,
    required this.aimRewindSeconds,
  }) : aimHistory = VrAimHistory(keepSeconds: math.max(0.25, aimRewindSeconds * 2.5));

  final double closeStrength;
  final double openStrength;
  final double aimRewindSeconds;
  final VrAimHistory aimHistory;

  VrPinchFinger? activeFinger;
  bool dragging = false;
  bool isSecondTapInPair = false;
  bool holdCancelledByMotion = false;
  bool holdCommitted = false;
  double pinchStartTime = 0.0;
  double? holdStartTime;
  double anchorAimX = 0.0;
  double anchorAimY = 0.0;
  double? anchorDepthMeters;
  VrPinchFinger? lastTapFinger;
  double lastTapTime = -10.0;

  void reset() {
    activeFinger = null;
    dragging = false;
    isSecondTapInPair = false;
    holdCancelledByMotion = false;
    holdCommitted = false;
    pinchStartTime = 0.0;
    holdStartTime = null;
    anchorAimX = 0.0;
    anchorAimY = 0.0;
    anchorDepthMeters = null;
    lastTapFinger = null;
    lastTapTime = -10.0;
    aimHistory.clear();
  }
}

/// Dual-hand, 4-finger **Pinch Tap**, **Double Pinch**, **Pinch on Hold**
/// (in-hand Menu), **Double Pinch on Hold** (Back/Exit), **Pinch Drag/Glide**,
/// and **Pinch Type** detector combining Schmitt-trigger hysteresis with
/// pre-pinch aim rewind.
///
/// Works identically across:
/// - **Mobile MediaPipe 21-point hands** (`updateFromLandmarks21`),
/// - **Desktop Estación Faro / coarse 2D hands** (`updateFromStrengths`).
class VrPinchTapAndTypeDetector {
  /// Virtual index clicks use the remaining optical gap, relative to the same
  /// open-hand reference as [VrHandLandmarks21.pinchStrengthFor]. Both bounds
  /// scale with the palm, independently of camera distance or handedness.
  static const _pinchRange =
      VrHandLandmarks21.openPinchRatio - VrHandLandmarks21.fullPinchRatio;
  static const indexClickClose =
      (VrHandLandmarks21.openPinchRatio * (1 - .75)) / _pinchRange;
  // A small reopening past the entry boundary releases a soft pinch. This
  // also preserves existing optical clicks that reopen to a strength of .32.
  static const indexClickOpen =
      (VrHandLandmarks21.openPinchRatio * (1 - .78)) / _pinchRange;
  VrPinchTapAndTypeDetector({
    this.closeStrength = 0.72,
    this.openStrength = 0.45,
    this.tapMaxDurationSeconds = 0.26,
    this.dragHoldDelaySeconds = 0.16,
    this.dragMinDisplacement = 0.045,
    this.doubleTapWindowSeconds = 0.42,
    this.holdMinDelaySeconds = 0.22,
    this.holdCommitDurationSeconds = 0.72,
    this.holdMaxDisplacement = 0.11,
    this.aimRewindSeconds = 0.10,
  });

  final double closeStrength;
  final double openStrength;
  final double tapMaxDurationSeconds;
  final double dragHoldDelaySeconds;
  final double dragMinDisplacement;
  final double doubleTapWindowSeconds;
  final double holdMinDelaySeconds;
  final double holdCommitDurationSeconds;
  final double holdMaxDisplacement;
  final double aimRewindSeconds;

  late final _PerHandPinchState _left = _PerHandPinchState(
    closeStrength: closeStrength,
    openStrength: openStrength,
    aimRewindSeconds: aimRewindSeconds,
  );
  late final _PerHandPinchState _right = _PerHandPinchState(
    closeStrength: closeStrength,
    openStrength: openStrength,
    aimRewindSeconds: aimRewindSeconds,
  );

  _PerHandPinchState _stateFor(ControllerHand hand) =>
      hand == ControllerHand.left ? _left : _right;

  /// Currently pinched finger for [hand], or `null` if open.
  VrPinchFinger? activeFingerFor(ControllerHand hand) =>
      _stateFor(hand).activeFinger;

  /// Whether [hand] is currently in an active pinch-drag / glide stroke.
  bool isDragging(ControllerHand hand) => _stateFor(hand).dragging;

  /// Updates detector state from a 21-point MediaPipe hand observation.
  List<VrPinchEvent> updateFromLandmarks21(
    VrHandLandmarks21 handLandmarks, {
    required double timeSeconds,
    double? aimX,
    double? aimY,
    vm.Vector3? rayOrigin,
    vm.Vector3? rayDirection,
  }) {
    final mid = handLandmarks.pinchMidpointUv(handLandmarks.dominantPinchFinger);
    final resolvedAimX = aimX ?? ((mid.x - 0.5) * 2.0).clamp(-1.0, 1.0);
    final resolvedAimY = aimY ?? ((0.5 - mid.y) * 2.0).clamp(-1.0, 1.0);
    return updateFromStrengths(
      hand: handLandmarks.hand,
      fingerStrengths: handLandmarks.allPinchStrengths,
      timeSeconds: timeSeconds,
      aimX: resolvedAimX,
      aimY: resolvedAimY,
      rayOrigin: rayOrigin,
      rayDirection: rayDirection,
    );
  }

  /// Updates detector state from normalized per-finger pinch strengths (`0..1`)
  /// or a single scalar index pinch (from Desktop Faro / 2D fallback).
  List<VrPinchEvent> updateFromStrengths({
    required ControllerHand hand,
    required Map<VrPinchFinger, double> fingerStrengths,
    required double timeSeconds,
    required double aimX,
    required double aimY,
    vm.Vector3? rayOrigin,
    vm.Vector3? rayDirection,
    bool indexClick = false,
    bool stationaryIndexShortcut = false,
    bool allowHold = true,
    double? depthMeters,
  }) {
    final state = _stateFor(hand);
    final events = <VrPinchEvent>[];

    // Record open-hand aim samples so closing the fingers can rewind ~100 ms
    // to cancel involuntary finger-closure ray pull (~5.6 deg on mobile).
    if (state.activeFinger == null) {
      state.aimHistory.add(
        VrAimRaySample(
          timeSeconds: timeSeconds,
          origin: (rayOrigin ?? vm.Vector3.zero()).clone(),
          direction: (rayDirection ?? vm.Vector3(0, 0, -1)).clone(),
          normalizedX: aimX,
          normalizedY: aimY,
        ),
      );
    }

    if (state.activeFinger == null) {
      // Find the strongest finger crossing the close threshold (mutual exclusion).
      VrPinchFinger? bestFinger;
      double bestStrength = 0.0;
      for (final f in VrPinchFinger.values) {
        final s = (fingerStrengths[f] ?? 0.0).clamp(0.0, 1.0);
        final close = indexClick && f == VrPinchFinger.indexFinger ? indexClickClose : closeStrength;
        if (s >= close && s > bestStrength) {
          bestStrength = s;
          bestFinger = f;
        }
      }
      if (bestFinger != null) {
        final rewound = state.aimHistory.sampleAt(
          timeSeconds - aimRewindSeconds,
        );
        state.activeFinger = bestFinger;
        state.dragging = false;
        state.isSecondTapInPair =
            state.lastTapFinger == bestFinger &&
            (timeSeconds - state.lastTapTime) <= doubleTapWindowSeconds;
        state.holdCancelledByMotion = false;
        state.holdCommitted = false;
        state.pinchStartTime = timeSeconds;
        state.holdStartTime = allowHold ? timeSeconds : null;
        state.anchorDepthMeters = depthMeters;
        state.anchorAimX = rewound?.normalizedX ?? aimX;
        state.anchorAimY = rewound?.normalizedY ?? aimY;
      }
      return events;
    }

    final currentFinger = state.activeFinger!;
    final shortcutIndex =
        stationaryIndexShortcut && currentFinger == VrPinchFinger.indexFinger;
    final currentStrength =
        (fingerStrengths[currentFinger] ?? 0.0).clamp(0.0, 1.0);
    final elapsed = math.max(0.0, timeSeconds - state.pinchStartTime);
    final dx = aimX - state.anchorAimX;
    final dy = aimY - state.anchorAimY;
    final planar = math.sqrt(dx * dx + dy * dy);
    final displacement = shortcutIndex && depthMeters != null && state.anchorDepthMeters != null
        ? math.max(planar, (depthMeters - state.anchorDepthMeters!).abs())
        : planar;
    if (displacement > holdMaxDisplacement) {
      state.holdCancelledByMotion = true;
    }

    final open = indexClick && currentFinger == VrPinchFinger.indexFinger ? indexClickOpen : openStrength;
    if (currentStrength < open) {
      // Pinch released!
      if (state.dragging) {
        events.add(
          VrPinchEvent(
            hand: hand,
            finger: currentFinger,
            kind: VrPinchGestureKind.dragEnd,
            strength: currentStrength,
            durationSeconds: elapsed,
            aimX: aimX,
            aimY: aimY,
            timestampSeconds: timeSeconds,
          ),
        );
      } else if (!state.holdCommitted &&
          (!shortcutIndex || elapsed < holdCommitDurationSeconds)) {
        final isDouble =
            state.isSecondTapInPair ||
            (state.lastTapFinger == currentFinger &&
                (timeSeconds - state.lastTapTime) <= doubleTapWindowSeconds);
        events.add(
          VrPinchEvent(
            hand: hand,
            finger: currentFinger,
            kind: isDouble
                ? VrPinchGestureKind.doubleTap
                : VrPinchGestureKind.tap,
            strength: closeStrength,
            durationSeconds: elapsed,
            aimX: state.anchorAimX,
            aimY: state.anchorAimY,
            timestampSeconds: timeSeconds,
          ),
        );
        state.lastTapFinger = isDouble ? null : currentFinger;
        state.lastTapTime = isDouble ? -10.0 : timeSeconds;
      }
      state.activeFinger = null;
      state.dragging = false;
      state.isSecondTapInPair = false;
      state.holdCancelledByMotion = false;
      state.holdCommitted = false;
      return events;
    }

    // Pinch remains held: check transition into Drag / Wordsphere Glide!
    if (!state.dragging) {
      // Reaching across the palm to another finger moves the measured palm
      // even with a steady laser. Allow 8% of depth during optical closure
      // (32 mm at 40 cm). Retain precise dragging for typing and other inputs.
      final closing = indexClick && currentFinger == VrPinchFinger.indexFinger &&
          elapsed <= tapMaxDurationSeconds;
      final dragThreshold = closing
          ? math.max(dragMinDisplacement, math.min(.08, holdMaxDisplacement))
          : dragMinDisplacement;
      if ((!shortcutIndex || !state.holdCommitted) &&
          ((!shortcutIndex && elapsed >= dragHoldDelaySeconds) ||
              displacement >= dragThreshold)) {
        state.dragging = true;
        if (shortcutIndex) state.holdCancelledByMotion = true;
        events.add(
          VrPinchEvent(
            hand: hand,
            finger: currentFinger,
            kind: VrPinchGestureKind.dragStart,
            strength: currentStrength,
            durationSeconds: elapsed,
            aimX: state.anchorAimX,
            aimY: state.anchorAimY,
            timestampSeconds: timeSeconds,
          ),
        );
        if (displacement > 1e-4) {
          events.add(
            VrPinchEvent(
              hand: hand,
              finger: currentFinger,
              kind: VrPinchGestureKind.dragUpdate,
              strength: currentStrength,
              durationSeconds: elapsed,
              aimX: aimX,
              aimY: aimY,
              timestampSeconds: timeSeconds,
            ),
          );
        }
      }
    } else {
      events.add(
        VrPinchEvent(
          hand: hand,
          finger: currentFinger,
          kind: VrPinchGestureKind.dragUpdate,
          strength: currentStrength,
          durationSeconds: elapsed,
          aimX: aimX,
          aimY: aimY,
          timestampSeconds: timeSeconds,
        ),
      );
    }

    // A folded finger may stay against the thumb while the index aims.
    // Only count uninterrupted time outside that pose towards Apps/Settings.
    // Keep the original press clock for taps: dropping aim after a long rest
    // must never manufacture a short click or commit a partially charged hold.
    if (!allowHold) {
      state.holdStartTime = null;
      return events;
    }
    final held = timeSeconds - (state.holdStartTime ??= timeSeconds);
    if (!state.holdCancelledByMotion &&
        !state.holdCommitted &&
        held >= holdMinDelaySeconds) {
      final span = math.max(
        0.05,
        holdCommitDurationSeconds - holdMinDelaySeconds,
      );
      final progress = ((held - holdMinDelaySeconds) / span).clamp(0.0, 1.0);
      events.add(
        VrPinchEvent(
          hand: hand,
          finger: currentFinger,
          kind: VrPinchGestureKind.holdProgress,
          strength: currentStrength,
          durationSeconds: held,
          aimX: state.anchorAimX,
          aimY: state.anchorAimY,
          timestampSeconds: timeSeconds,
          holdProgress: progress,
          isDoublePinchHold: state.isSecondTapInPair,
        ),
      );
      if (progress >= 1.0) {
        state.holdCommitted = true;
        state.lastTapFinger = null;
        state.lastTapTime = -10.0;
        events.add(
          VrPinchEvent(
            hand: hand,
            finger: currentFinger,
            kind: VrPinchGestureKind.holdCommit,
            strength: currentStrength,
            durationSeconds: held,
            aimX: state.anchorAimX,
            aimY: state.anchorAimY,
            timestampSeconds: timeSeconds,
            holdProgress: 1.0,
            isDoublePinchHold: state.isSecondTapInPair,
          ),
        );
      }
    }

    return events;
  }

  /// Releases tracking state when a hand leaves the camera frame.
  /// If a drag was active, emits a synthetic `dragEnd` so Wordsphere cleanly
  /// closes instead of getting stuck.
  List<VrPinchEvent> clearHand(
    ControllerHand hand, {
    required double timeSeconds,
  }) {
    final state = _stateFor(hand);
    final events = <VrPinchEvent>[];
    if (state.activeFinger != null && state.dragging) {
      events.add(
        VrPinchEvent(
          hand: hand,
          finger: state.activeFinger!,
          kind: VrPinchGestureKind.dragEnd,
          strength: 0.0,
          durationSeconds: math.max(0.0, timeSeconds - state.pinchStartTime),
          aimX: state.anchorAimX,
          aimY: state.anchorAimY,
          timestampSeconds: timeSeconds,
        ),
      );
    }
    state.reset();
    return events;
  }

  void reset() {
    _left.reset();
    _right.reset();
  }
}

/// Resting-hand **PinchType** chord-sequence decoder (inspired by Meta Reality
/// Labs' *PinchType* and adapted to Spanish/English Wordsphere lexicons).
///
/// Users rest their hands comfortably without aiming mid-air: each thumb-to-finger
/// tap appends a finger code, and the pre-indexed lexicon disambiguates matching
/// words in `O(1)` time.
///
/// Supports both:
/// - **Bimanual 8-finger QWERTY columns** (`bimanual: true`, default):
///   - `L-pinky`: `q a z` · `L-ring`: `w s x` · `L-middle`: `e d c` · `L-index`: `r f v t g b`
///   - `R-index`: `y h n u j m` · `R-middle`: `i k` · `R-ring`: `o l ñ` · `R-pinky`: `p`
/// - **Single-hand 4-finger mode** (`bimanual: false`):
///   - `index`: `e r t d f g c v b` · `middle`: `a s w q z x`
///   - `ring`: `i o u y h j k l n ñ` · `pinky`: `p m`
class VrPinchTypeWordDecoder {
  VrPinchTypeWordDecoder({
    required Iterable<String> words,
    this.bimanual = true,
  }) {
    _buildIndex(words);
  }

  final bool bimanual;
  final Map<String, List<String>> _exactByCode = <String, List<String>>{};
  final Map<String, List<String>> _prefixByCode = <String, List<String>>{};
  final List<String> _bufferCodes = <String>[];

  static const Map<String, String> _bimanualCharToCode = <String, String>{
    'q': 'L4', 'a': 'L4', 'z': 'L4',
    'w': 'L3', 's': 'L3', 'x': 'L3',
    'e': 'L2', 'd': 'L2', 'c': 'L2',
    'r': 'L1', 'f': 'L1', 'v': 'L1', 't': 'L1', 'g': 'L1', 'b': 'L1',
    'y': 'R1', 'h': 'R1', 'n': 'R1', 'u': 'R1', 'j': 'R1', 'm': 'R1',
    'i': 'R2', 'k': 'R2',
    'o': 'R3', 'l': 'R3', 'ñ': 'R3',
    'p': 'R4',
  };

  static const Map<String, String> _singleHandCharToCode = <String, String>{
    'e': '1', 'r': '1', 't': '1', 'd': '1', 'f': '1', 'g': '1',
    'c': '1', 'v': '1', 'b': '1',
    'a': '2', 's': '2', 'w': '2', 'q': '2', 'z': '2', 'x': '2',
    'i': '3', 'o': '3', 'u': '3', 'y': '3', 'h': '3', 'j': '3',
    'k': '3', 'l': '3', 'n': '3', 'ñ': '3',
    'p': '4', 'm': '4',
  };

  /// Encodes a single `(hand, finger)` pinch tap into its symbolic chord token.
  String codeForTap(ControllerHand hand, VrPinchFinger finger) {
    final digit = switch (finger) {
      VrPinchFinger.indexFinger => '1',
      VrPinchFinger.middleFinger => '2',
      VrPinchFinger.ringFinger => '3',
      VrPinchFinger.pinkyFinger => '4',
    };
    if (!bimanual) return digit;
    return '${hand == ControllerHand.left ? 'L' : 'R'}$digit';
  }

  /// Normalizes accents while preserving Spanish `ñ`.
  static String normalizeLetter(String ch) => switch (ch.toLowerCase()) {
    'á' || 'à' || 'ä' || 'â' => 'a',
    'é' || 'è' || 'ë' || 'ê' => 'e',
    'í' || 'ì' || 'ï' || 'î' => 'i',
    'ó' || 'ò' || 'ö' || 'ô' => 'o',
    'ú' || 'ù' || 'ü' || 'û' => 'u',
    final other => other,
  };

  /// Encodes an entire word into its PinchType sequence key, or `null` if it
  /// contains non-alphabetic characters.
  String? encodeWord(String word) {
    final table = bimanual ? _bimanualCharToCode : _singleHandCharToCode;
    final out = StringBuffer();
    for (var i = 0; i < word.length; i++) {
      final norm = normalizeLetter(word[i]);
      final code = table[norm];
      if (code == null) return null;
      if (out.isNotEmpty) out.write('-');
      out.write(code);
    }
    return out.isEmpty ? null : out.toString();
  }

  void _buildIndex(Iterable<String> words) {
    final seen = <String>{};
    for (final raw in words) {
      final w = raw.trim();
      if (w.isEmpty || !seen.add(w.toLowerCase())) continue;
      final code = encodeWord(w);
      if (code == null) continue;
      final exact = _exactByCode.putIfAbsent(code, () => <String>[]);
      if (exact.length < 8) exact.add(w);

      // Index prefixes so live autocomplete shows predictions mid-word.
      final parts = code.split('-');
      final prefixBuf = StringBuffer();
      for (var i = 0; i < parts.length; i++) {
        if (i > 0) prefixBuf.write('-');
        prefixBuf.write(parts[i]);
        final key = prefixBuf.toString();
        final bucket = _prefixByCode.putIfAbsent(key, () => <String>[]);
        if (bucket.length < 6 && !bucket.contains(w)) {
          bucket.add(w);
        }
      }
    }
  }

  /// Active sequence of finger codes typed so far (e.g. `['R1', 'R3', 'R3', 'L4']`).
  List<String> get activeCodes => List<String>.unmodifiable(_bufferCodes);

  bool get hasInput => _bufferCodes.isNotEmpty;

  /// Appends a finger tap and returns ranked candidate words.
  List<String> pushFingerTap(
    ControllerHand hand,
    VrPinchFinger finger, {
    int limit = 5,
  }) {
    _bufferCodes.add(codeForTap(hand, finger));
    return candidates(limit: limit);
  }

  /// Removes the most recent finger tap.
  bool backspace() {
    if (_bufferCodes.isEmpty) return false;
    _bufferCodes.removeLast();
    return true;
  }

  void clear() => _bufferCodes.clear();

  /// Ranked candidate words matching the current finger-tap sequence (exact
  /// length matches first, followed by shortest prefix completions).
  List<String> candidates({int limit = 5}) {
    if (_bufferCodes.isEmpty || limit <= 0) return const <String>[];
    final key = _bufferCodes.join('-');
    final result = <String>[];
    final exact = _exactByCode[key];
    if (exact != null) {
      for (final w in exact) {
        if (result.length >= limit) return result;
        result.add(w);
      }
    }
    final prefixed = _prefixByCode[key];
    if (prefixed != null) {
      for (final w in prefixed) {
        if (result.length >= limit) break;
        if (!result.contains(w)) result.add(w);
      }
    }
    return result;
  }

  String? get topCandidate {
    final list = candidates(limit: 1);
    return list.isEmpty ? null : list.first;
  }

  /// Commits the current candidate (or candidate at [candidateIndex]) and clears
  /// the chord buffer.
  String? commit({int candidateIndex = 0}) {
    final list = candidates(limit: candidateIndex + 1);
    clear();
    if (list.isEmpty) return null;
    return list[candidateIndex.clamp(0, list.length - 1)];
  }
}
