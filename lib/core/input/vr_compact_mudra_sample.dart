import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import 'controller_state.dart' show ControllerHand;
import 'vr_vmudra_engine.dart'
    show
        VrDigitCurlState,
        VrVMudraCameraRole,
        VrHandMudraSignature,
        VrPalmOrientationZone,
        VrThumbContactChannel;
import 'vr_hand_gesture_and_swim.dart' show VrHandPosture;

/// Ultra-compact (`~42 bytes` on wire) edge-computed 5-digit vMudra
/// observation produced locally on ANY camera node:
/// - **`C1` (`visorUltraWide`)** — 1D / 2D / 3D Visor smartphone camera,
/// - **`C3` (`joystickUpward`)** — 2D-A / 3D Smartphone Joystick upward camera,
/// - **`C_PC` (`desktopFaro`)** — 2D-B / 3D PC Estación Faro frontal webcam.
///
/// Carrying continuous 5-digit curls, thumb-contact channel, palm zone, index
/// compass vector, and knuckle-relative Finger-Walk phase avoids transmitting
/// raw 42-point 3D skeletons over Wi-Fi/LAN while enabling full **243+ vMudra**
/// per-digit multi-camera fusion and 0-cut handoffs across 1D, 2D, and 3D.
class VrCompactMudraSample {
  const VrCompactMudraSample({
    required this.hand,
    required this.cameraRole,
    required this.confidence,
    required this.thumbCurl,
    required this.indexCurl,
    required this.middleCurl,
    required this.ringCurl,
    required this.pinkyCurl,
    this.thumbContact = VrThumbContactChannel.none,
    this.palmZone = VrPalmOrientationZone.forward,
    this.palmX = 0.5,
    this.palmY = 0.5,
    this.palmDepthMeters = 0.50,
    this.aimSteerX = 0.0,
    this.aimForwardY = 1.0,
    this.indexMiddlePhaseY = 0.0,
    this.indexMiddlePhaseZ = 0.0,
    this.hasDetailedDigits = true,
  });

  final ControllerHand hand;
  final VrVMudraCameraRole cameraRole;
  final double confidence;

  /// Continuous normalized finger curls (`0.0` straight .. `1.0` folded).
  final double thumbCurl;
  final double indexCurl;
  final double middleCurl;
  final double ringCurl;
  final double pinkyCurl;

  final VrThumbContactChannel thumbContact;
  final VrPalmOrientationZone palmZone;

  /// Normalized palm center in this camera's image frame (`0.0 .. 1.0`).
  final double palmX;
  final double palmY;
  final double palmDepthMeters;

  /// 360-degree Index Compass horizontal/forward unit components (`-1.0..+1.0`).
  final double aimSteerX;
  final double aimForwardY;

  /// Scale-normalized knuckle-relative Index-minus-Middle tip phase
  /// `((tip8 - mcp5) - (tip12 - mcp9)) / palmScale` along Y and Z axes so
  /// Padacara Finger-Walk works directly over Wi-Fi/LAN from Joystick or PC!
  final double indexMiddlePhaseY;
  final double indexMiddlePhaseZ;

  /// True when extracted from a full 21-point hand skeleton (vs coarse fallback).
  final bool hasDetailedDigits;

  double get openness =>
      (1.0 - (thumbCurl + indexCurl + middleCurl + ringCurl + pinkyCurl) / 5.0)
          .clamp(0.0, 1.0);

  /// Whether the wrist and knuckles span a palm in the supplied coordinates.
  /// This uses all three axes. An edge-on metric hand keeps its width in Z;
  /// a flat projection with coincident knuckles cannot establish a fingertip
  /// contact. The area ratio is independent of hand size and camera rotation.
  static bool hasUsablePalmGeometry(List<vm.Vector3> points) {
    if (points.length != 21) return false;
    final wrist = points[0], middle = points[9];
    final index = points[5], little = points[17];
    final ax = little.x - index.x,
        ay = little.y - index.y,
        az = little.z - index.z;
    final bx = middle.x - wrist.x,
        by = middle.y - wrist.y,
        bz = middle.z - wrist.z;
    final across2 = ax * ax + ay * ay + az * az;
    final along2 = bx * bx + by * by + bz * bz;
    final longer2 = math.max(across2, along2);
    final dot = ax * bx + ay * by + az * bz;
    // Reject a palm with less than 12% of its longer baseline observable
    // perpendicular to that baseline. Typical front-facing palms are far wider.
    return longer2.isFinite &&
        longer2 > 1e-10 &&
        across2 * along2 - dot * dot > .0144 * longer2 * longer2;
  }

  /// Extracts a compact multi-view vMudra observation directly from MediaPipe
  /// 21-point normalized landmarks (`0 = wrist`, `4 = thumb`, `8/12/16/20 = tips`).
  factory VrCompactMudraSample.fromLandmarks21({
    required ControllerHand hand,
    required VrVMudraCameraRole cameraRole,
    required List<vm.Vector3> landmarks21Normalized,
    List<vm.Vector3>? worldLandmarks21,
    required double confidence,
    double palmDepthMeters = 0.50,
  }) {
    final normPts = landmarks21Normalized;
    final metricValid =
        worldLandmarks21 != null && hasUsablePalmGeometry(worldLandmarks21);
    if (!metricValid && !hasUsablePalmGeometry(normPts)) {
      return VrCompactMudraSample.fromCoarsePose(
        hand: hand,
        cameraRole: cameraRole,
        confidence: 0,
        palmDepthMeters: palmDepthMeters,
      );
    }
    final pts = metricValid ? worldLandmarks21 : normPts;
    final wrist = pts[0];
    final middleMcp = pts[9];
    final palmScale = math.max(0.035, (middleMcp - wrist).length);
    final palmCenter =
        (wrist + pts[5] + pts[9] + pts[13] + pts[17]) * (1.0 / 5.0);
    // Always derive normalized [0..1] screen palm coordinates from normPts so
    // bimanual spatial overlap (Dhyana / Anjali) stays accurate even when 3D
    // isotropic worldLandmarks21 (centered at 0,0,0) drive curls & contacts.
    final normPalmCenter = normPts.length == 21
        ? (normPts[0] + normPts[5] + normPts[9] + normPts[13] + normPts[17]) *
              .2
        : vm.Vector3(.5, .5, 0);

    final cThumb = _computeThumbCurl(pts, palmScale);
    final cIndex = _computeFingerCurl(pts, 5, 6, 7, 8, palmScale);
    final cMiddle = _computeFingerCurl(pts, 9, 10, 11, 12, palmScale);
    final cRing = _computeFingerCurl(pts, 13, 14, 15, 16, palmScale);
    final cPinky = _computeFingerCurl(pts, 17, 18, 19, 20, palmScale);

    // Scale-invariant thumb contact channel.
    final thumbTip = pts[4];
    var contact = VrThumbContactChannel.none;
    final palm2 = palmScale * palmScale;
    var bestDistance2 = .34 * .34 * palm2;
    void checkTip(int idx, VrThumbContactChannel ch) {
      final distance2 = thumbTip.distanceToSquared(pts[idx]);
      if (idx == 8 && cIndex < .24 && distance2 >= .24 * .24 * palm2) {
        return;
      }
      if (distance2 < bestDistance2) {
        bestDistance2 = distance2;
        contact = ch;
      }
    }

    checkTip(8, VrThumbContactChannel.indexTip);
    checkTip(12, VrThumbContactChannel.middleTip);
    checkTip(16, VrThumbContactChannel.ringTip);
    checkTip(20, VrThumbContactChannel.littleTip);
    if (contact == VrThumbContactChannel.none &&
        thumbTip.distanceToSquared(palmCenter) < .36 * .36 * palm2) {
      contact = VrThumbContactChannel.palmCenter;
    }

    final palmZone = _estimatePalmZone(hand, pts, palmCenter);

    // Index compass direction in camera-up coordinates.
    final idxRaw = pts[8] - pts[5];
    final vx = idxRaw.x;
    final vy = -idxRaw.y;
    final len2D = math.sqrt(vx * vx + vy * vy);
    final double aimX;
    final double aimY;
    if (len2D < palmScale * 0.30) {
      aimX = 0.0;
      aimY = 1.0;
    } else {
      aimX = (vx / len2D).clamp(-1.0, 1.0);
      aimY = (vy / len2D).clamp(-1.0, 1.0);
    }

    // Knuckle-relative differential phase for Padacara Finger-Walk.
    final relIdx = (pts[8] - pts[5]) / palmScale;
    final relMid = (pts[12] - pts[9]) / palmScale;
    final phaseDelta = relIdx - relMid;

    return VrCompactMudraSample(
      hand: hand,
      cameraRole: cameraRole,
      confidence: confidence.clamp(0.0, 1.0),
      thumbCurl: cThumb,
      indexCurl: cIndex,
      middleCurl: cMiddle,
      ringCurl: cRing,
      pinkyCurl: cPinky,
      thumbContact: contact,
      palmZone: palmZone,
      palmX: normPalmCenter.x.clamp(0.0, 1.0),
      palmY: normPalmCenter.y.clamp(0.0, 1.0),
      palmDepthMeters: palmDepthMeters.clamp(0.15, 2.50),
      aimSteerX: aimX,
      aimForwardY: aimY,
      indexMiddlePhaseY: phaseDelta.y.clamp(-3.0, 3.0),
      indexMiddlePhaseZ: phaseDelta.z.clamp(-3.0, 3.0),
      hasDetailedDigits: true,
    );
  }

  /// Lightweight fallback sample when a remote camera node (such as legacy
  /// Desktop Faro or coarse Joystick vision) provides posture/pinch without
  /// 21-point landmarks yet.
  factory VrCompactMudraSample.fromCoarsePose({
    required ControllerHand hand,
    required VrVMudraCameraRole cameraRole,
    required double confidence,
    VrHandPosture posture = VrHandPosture.unknown,
    double openness = 0.5,
    bool isPinching = false,
    double palmX = 0.5,
    double palmY = 0.5,
    double palmDepthMeters = 0.55,
  }) {
    final sig = switch (posture) {
      VrHandPosture.openPalm => VrHandMudraSignature.fromCoarsePose(
        hand: hand,
        isPinching: false,
        isOpenPalm: true,
        depthMeters: palmDepthMeters,
      ),
      VrHandPosture.fist => VrHandMudraSignature.fromCoarsePose(
        hand: hand,
        isPinching: false,
        isFist: true,
        depthMeters: palmDepthMeters,
      ),
      VrHandPosture.pinch => VrHandMudraSignature.fromCoarsePose(
        hand: hand,
        isPinching: true,
        depthMeters: palmDepthMeters,
      ),
      VrHandPosture.pointing => VrHandMudraSignature(
        hand: hand,
        thumb: VrDigitCurlState.folded,
        index: VrDigitCurlState.extended,
        middle: VrDigitCurlState.folded,
        ring: VrDigitCurlState.folded,
        little: VrDigitCurlState.folded,
        depthMeters: palmDepthMeters,
      ),
      VrHandPosture.peace => VrHandMudraSignature(
        hand: hand,
        thumb: VrDigitCurlState.folded,
        index: VrDigitCurlState.extended,
        middle: VrDigitCurlState.extended,
        ring: VrDigitCurlState.folded,
        little: VrDigitCurlState.folded,
        depthMeters: palmDepthMeters,
      ),
      VrHandPosture.thumbsUp => VrHandMudraSignature(
        hand: hand,
        thumb: VrDigitCurlState.extended,
        index: VrDigitCurlState.folded,
        middle: VrDigitCurlState.folded,
        ring: VrDigitCurlState.folded,
        little: VrDigitCurlState.folded,
        depthMeters: palmDepthMeters,
      ),
      VrHandPosture.rockOn => VrHandMudraSignature(
        hand: hand,
        thumb: VrDigitCurlState.extended,
        index: VrDigitCurlState.extended,
        middle: VrDigitCurlState.folded,
        ring: VrDigitCurlState.folded,
        little: VrDigitCurlState.extended,
        depthMeters: palmDepthMeters,
      ),
      VrHandPosture.unknown => VrHandMudraSignature.fromCoarsePose(
        hand: hand,
        isPinching: isPinching,
        isOpenPalm: openness >= 0.72,
        isFist: openness <= 0.24,
        depthMeters: palmDepthMeters,
      ),
    };

    double curlFor(VrDigitCurlState s) => switch (s) {
      VrDigitCurlState.extended => 0.14,
      VrDigitCurlState.arched => 0.48,
      VrDigitCurlState.folded => 0.88,
    };

    return VrCompactMudraSample(
      hand: hand,
      cameraRole: cameraRole,
      confidence: (confidence * 0.78).clamp(0.0, 1.0),
      thumbCurl: curlFor(sig.thumb),
      indexCurl: curlFor(sig.index),
      middleCurl: curlFor(sig.middle),
      ringCurl: curlFor(sig.ring),
      pinkyCurl: curlFor(sig.little),
      thumbContact: sig.thumbContact,
      palmZone: sig.palmZone,
      palmX: palmX.clamp(0.0, 1.0),
      palmY: palmY.clamp(0.0, 1.0),
      palmDepthMeters: palmDepthMeters.clamp(0.15, 2.50),
      hasDetailedDigits: false,
    );
  }

  /// Encodes this observation into an ultra-compact `~42-byte` ASCII wire string
  /// (`H|R|C|t,i,m,r,p|ct|pz|px,py,dm|ax,ay|wy,wz|d`).
  String toWireString() {
    final h = hand == ControllerHand.left ? 'L' : 'R';
    final r = switch (cameraRole) {
      VrVMudraCameraRole.visorUltraWide => 'v',
      VrVMudraCameraRole.joystickUpward => 'j',
      VrVMudraCameraRole.desktopFaro => 'p',
    };
    int q01(double v) => (v.clamp(0.0, 1.0) * 100).round();
    int qs1(double v) => (v.clamp(-1.0, 1.0) * 100).round();
    int qp(double v) => (v.clamp(-3.0, 3.0) * 100).round();
    final dm = (palmDepthMeters.clamp(0.15, 2.50) * 100).round();
    final dFlag = hasDetailedDigits ? '1' : '0';
    return '$h|$r|${q01(confidence)}|'
        '${q01(thumbCurl)},${q01(indexCurl)},${q01(middleCurl)},${q01(ringCurl)},${q01(pinkyCurl)}|'
        '${thumbContact.symbol}|${palmZone.symbol}|'
        '${q01(palmX)},${q01(palmY)},$dm|'
        '${qs1(aimSteerX)},${qs1(aimForwardY)}|'
        '${qp(indexMiddlePhaseY)},${qp(indexMiddlePhaseZ)}|$dFlag';
  }

  /// Parses a compact wire string produced by [toWireString].
  static VrCompactMudraSample? tryParseWire(
    String? raw, {
    VrVMudraCameraRole? roleOverride,
  }) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('|');
    if (parts.length < 9) return null;

    final hand = parts[0] == 'L'
        ? ControllerHand.left
        : (parts[0] == 'R' ? ControllerHand.right : null);
    if (hand == null) return null;

    final role =
        roleOverride ??
        switch (parts[1]) {
          'v' => VrVMudraCameraRole.visorUltraWide,
          'j' => VrVMudraCameraRole.joystickUpward,
          'p' => VrVMudraCameraRole.desktopFaro,
          _ => VrVMudraCameraRole.joystickUpward,
        };

    final conf = int.tryParse(parts[2]);
    final curls = parts[3].split(',');
    final palm = parts[6].split(',');
    final aim = parts[7].split(',');
    final walk = parts[8].split(',');
    if (conf == null ||
        curls.length != 5 ||
        palm.length != 3 ||
        aim.length != 2 ||
        walk.length != 2) {
      return null;
    }

    double? parsePct(String s, {double min = 0.0, double max = 1.0}) {
      final v = int.tryParse(s);
      if (v == null) return null;
      return (v / 100.0).clamp(min, max);
    }

    final c0 = parsePct(curls[0]);
    final c1 = parsePct(curls[1]);
    final c2 = parsePct(curls[2]);
    final c3 = parsePct(curls[3]);
    final c4 = parsePct(curls[4]);
    final px = parsePct(palm[0]);
    final py = parsePct(palm[1]);
    final dm = parsePct(palm[2], min: 0.15, max: 2.50);
    final ax = parsePct(aim[0], min: -1.0, max: 1.0);
    final ay = parsePct(aim[1], min: -1.0, max: 1.0);
    final wy = parsePct(walk[0], min: -3.0, max: 3.0);
    final wz = parsePct(walk[1], min: -3.0, max: 3.0);
    if (c0 == null ||
        c1 == null ||
        c2 == null ||
        c3 == null ||
        c4 == null ||
        px == null ||
        py == null ||
        dm == null ||
        ax == null ||
        ay == null ||
        wy == null ||
        wz == null) {
      return null;
    }

    var contact = VrThumbContactChannel.none;
    for (final ch in VrThumbContactChannel.values) {
      if (ch.symbol == parts[4]) {
        contact = ch;
        break;
      }
    }
    var zone = VrPalmOrientationZone.forward;
    for (final z in VrPalmOrientationZone.values) {
      if (z.symbol == parts[5]) {
        zone = z;
        break;
      }
    }
    final detailed = parts.length >= 10 ? parts[9] != '0' : true;

    return VrCompactMudraSample(
      hand: hand,
      cameraRole: role,
      confidence: (conf / 100.0).clamp(0.0, 1.0),
      thumbCurl: c0,
      indexCurl: c1,
      middleCurl: c2,
      ringCurl: c3,
      pinkyCurl: c4,
      thumbContact: contact,
      palmZone: zone,
      palmX: px,
      palmY: py,
      palmDepthMeters: dm,
      aimSteerX: ax,
      aimForwardY: ay,
      indexMiddlePhaseY: wy,
      indexMiddlePhaseZ: wz,
      hasDetailedDigits: detailed,
    );
  }

  static double _computeFingerCurl(
    List<vm.Vector3> pts,
    int mcpIdx,
    int pipIdx,
    int dipIdx,
    int tipIdx,
    double palmScale,
  ) {
    final wrist = pts[0];
    final tipRatio = (pts[tipIdx] - wrist).length / palmScale;
    final pipRatio = (pts[pipIdx] - wrist).length / palmScale;
    final ratioExtension = ((tipRatio - 0.85) / 0.85).clamp(0.0, 1.0);
    final tipBeyondPip = tipRatio < pipRatio * 0.98 ? 0.25 : 0.0;
    final ratioCurl = (1.0 - ratioExtension + tipBeyondPip).clamp(0.0, 1.0);

    final anglePip = _segmentBendCurl(pts[mcpIdx], pts[pipIdx], pts[dipIdx]);
    final angleDip = _segmentBendCurl(pts[pipIdx], pts[dipIdx], pts[tipIdx]);
    final angleCurl = (anglePip * 0.62 + angleDip * 0.38).clamp(0.0, 1.0);
    return (ratioCurl * 0.56 + angleCurl * 0.44).clamp(0.0, 1.0);
  }

  static double _computeThumbCurl(List<vm.Vector3> pts, double palmScale) {
    final spreadPinky = (pts[4] - pts[17]).length / palmScale;
    final spreadIndex = (pts[4] - pts[5]).length / palmScale;
    final spreadScore =
        (((spreadPinky - 0.68) / 0.62).clamp(0.0, 1.0) * 0.65 +
                ((spreadIndex - 0.30) / 0.42).clamp(0.0, 1.0) * 0.35)
            .clamp(0.0, 1.0);
    final angleCurl =
        (_segmentBendCurl(pts[1], pts[2], pts[3]) * 0.45 +
                _segmentBendCurl(pts[2], pts[3], pts[4]) * 0.55)
            .clamp(0.0, 1.0);
    return ((1.0 - spreadScore) * 0.65 + angleCurl * 0.35).clamp(0.0, 1.0);
  }

  static double _segmentBendCurl(vm.Vector3 a, vm.Vector3 b, vm.Vector3 c) {
    final v1 = b - a;
    final v2 = c - b;
    final l1 = v1.length;
    final l2 = v2.length;
    if (l1 < 1e-5 || l2 < 1e-5) return 0.5;
    final cosTheta = (v1.dot(v2) / (l1 * l2)).clamp(-1.0, 1.0);
    return ((1.0 - cosTheta) / 1.35).clamp(0.0, 1.0);
  }

  static VrPalmOrientationZone _estimatePalmZone(
    ControllerHand hand,
    List<vm.Vector3> pts,
    vm.Vector3 palmCenter,
  ) {
    vm.Vector3 up(vm.Vector3 p) => vm.Vector3(p.x, -p.y, p.z);
    final across = up(pts[17]) - up(pts[5]);
    final along = up(palmCenter) - up(pts[0]);
    final n = hand == ControllerHand.right
        ? across.cross(along)
        : along.cross(across);
    // Only direction matters. A small well-resolved palm has a small normal.
    if (n.length2 <= 1e-10 * across.length2 * along.length2) {
      return VrPalmOrientationZone.forward;
    }
    if (n.y.abs() >= n.x.abs() && n.y.abs() >= n.z.abs()) {
      return n.y > 0
          ? VrPalmOrientationZone.upwardSky
          : VrPalmOrientationZone.downwardEarth;
    }
    if (n.z.abs() >= n.x.abs()) {
      return n.z > 0
          ? VrPalmOrientationZone.forward
          : VrPalmOrientationZone.towardSelf;
    }
    final inward =
        (hand == ControllerHand.right && n.x < 0) ||
        (hand == ControllerHand.left && n.x > 0);
    return inward
        ? VrPalmOrientationZone.inwardCenter
        : VrPalmOrientationZone.outward;
  }
}
