/// vrlizate — VR 3D engine for Flutter.
///
/// Complete VR framework: scene graph, PBR materials, mesh rendering,
/// lighting with shadows, stereoscopic projection, head/hand tracking,
/// raycasting, spatial UI, locomotion, physics, animation with skeletal
/// deformation, glTF loading, effects, and WebXR session management.
///
/// ```dart
/// import 'package:vrlizate/vrlizate.dart';
///
/// final engine = VREngine();
/// engine.scene.add(LitMeshNode(
///   geometry: CubeGeometry(),
///   material: PBRMaterial(color: Color(0xFF2E90FA), metallic: 0.8),
/// ));
/// engine.scene.add(Light.directional());
/// engine.enableHeadTracking();
/// engine.start();
///
/// CustomPaint(painter: engine.stereoPainter)
/// ```
library;

// ============ Core — Math ============
export 'core/math/aabb.dart';
export 'core/math/transform3d.dart';
export 'core/math/two_bone_ik.dart';

// ============ Core — Direct Native Interop (FFIgen Obj-C / JNI C-ABI) ============
export 'core/interop/vr_direct_native_interop.dart';

// ============ Core — Camera ============
export 'core/camera/camera_rig.dart';
export 'core/camera/vr_camera.dart';

// ============ Core — Optical & Kinematic Tracking ============
export 'core/tracking/kabsch_horizon_aligner.dart';
export 'core/tracking/kinematic_bone_chain.dart';
export 'core/tracking/multiview_dlt_triangulator.dart';
export 'core/tracking/temporal_landmark_stabilizer.dart';
export 'core/tracking/vr_head_pose_fusion.dart';
export 'core/tracking/vr_position_filter.dart';
export 'core/tracking/vr_yaw_aligner.dart';

// ============ Core — Performance & Thermal Governor ============
export 'core/performance/vr_thermal_governor.dart';

// ============ Core — Input ============
export 'core/input/controller_state.dart';
export 'core/input/desktop_input.dart';
export 'core/input/drivers/vr_gamepad_driver.dart';
export 'core/input/drivers/vr_laser_pointer_driver.dart';
export 'core/input/drivers/vr_remote_touchpad_driver.dart';
export 'core/input/gaze_pointer.dart';
export 'core/input/hand_state.dart';
export 'core/input/hand_tracking_driver.dart';
export 'core/input/head_tracker.dart';
export 'core/input/inertial_tap_detector.dart';
export 'core/input/input_fusion.dart';
export 'core/input/ultrasonic_gesture.dart';
export 'core/input/vr_core_motion_gyroscope.dart';
export 'core/input/vr_compact_mudra_sample.dart';
export 'core/input/vr_emudra_engine.dart';
export 'core/input/vr_input_arbiter.dart';
export 'core/input/vr_input_event_bus.dart';
export 'core/input/vr_pinch_aim_history.dart';
export 'core/input/vr_pinch_tap_and_type_detector.dart';
export 'core/input/vr_hand_gesture_and_swim.dart';
export 'core/input/vr_sensor_capabilities.dart';
export 'core/input/vr_spatial_input_state.dart';
export 'core/input/vr_stick_edge_turn.dart';
export 'core/input/wifi_rtt.dart';
export 'core/input/wifi_sensing.dart';

// ============ Core — Network ============
export 'core/network/vr_controller_binary_protocol.dart';
export 'core/network/vr_controller_protocol.dart';
export 'core/network/vr_controller_transport.dart';
export 'core/network/vr_local_socket_transport.dart';
export 'core/network/vr_pairing_payload.dart';
export 'core/network/vr_remote_controller_session.dart';
export 'core/network/vr_remote_imu_controller.dart';
export 'core/network/vr_remote_pose_predictor.dart';
export 'core/network/vr_transport.dart';

// ============ Core — Projection ============
export 'core/projection/stereoscopic_projection.dart';

// ============ Core — Rendering ============
export 'core/rendering/gpu_renderer.dart';
export 'core/rendering/render_pass.dart';
export 'core/rendering/shader_program.dart';
export 'core/rendering/vr_gpu_target_descriptor.dart';
export 'core/rendering/vr_renderer.dart';

// ============ Core — Engine ============
export 'core/engine/vr_engine.dart';

// ============ Scene Graph ============
export 'scene/geometry.dart';
export 'scene/light.dart';
export 'scene/material.dart';
export 'scene/mesh.dart';
export 'scene/node.dart';
export 'scene/pbr_material.dart';
export 'scene/scene.dart';
export 'scene/shadow.dart';
export 'scene/texture.dart';
export 'scene/vr_water_normal_synth.dart';
export 'scene/vr_controller_avatar_node.dart';
export 'scene/vr_controller_arm_model.dart';
export 'scene/vrlizate_scene.dart';
export 'scene/hologram_node.dart';
export 'scene/wifi_radar_node.dart';

// ============ Primitives ============
export 'scene/primitives/cube_geometry.dart';
export 'scene/primitives/cylinder_geometry.dart';
export 'scene/primitives/plane_geometry.dart';
export 'scene/primitives/sphere_geometry.dart';
export 'scene/primitives/shared_primitives.dart';

// ============ Animation ============
export 'animation/animation_clip.dart';
export 'animation/animation_mixer.dart';
export 'animation/keyframe.dart';
export 'animation/procedural_curves.dart';
export 'animation/skeleton.dart';
export 'animation/skin_deformer.dart';

// ============ Interaction ============
export 'interaction/grabbable.dart';
export 'interaction/pointable.dart';
export 'interaction/raycast.dart';

// ============ Locomotion ============
export 'interaction/locomotion/fly.dart';
export 'interaction/locomotion/teleport.dart';
export 'interaction/locomotion/walk.dart';
export 'interaction/locomotion/walk_in_place.dart';

// ============ Spatial UI ============
export 'spatial_ui/billboard.dart';
export 'spatial_ui/panel.dart';
export 'spatial_ui/spatial_button.dart';
export 'spatial_ui/spatial_navigation_arrow.dart';
export 'spatial_ui/spatial_text.dart';

// ============ Physics ============
export 'physics/rigid_body.dart';

// ============ Loaders ============
export 'loaders/gltf_parser.dart';

// ============ Effects ============
export 'effects/bloom.dart';
export 'effects/device_params.dart';
export 'effects/distortion_mesh.dart';
export 'effects/fog.dart';
export 'effects/hybrid_ray_tracer.dart';
export 'effects/lens_distortion.dart';
export 'effects/ssao.dart';
export 'effects/vignette.dart';

// ============ XR ============
export 'xr/webxr_session.dart';

// ============ Debug ============
export 'debug/debug_overlay.dart';
export 'debug/grid_floor.dart';

// ============ Legacy Components ============
export 'components/vr_element.dart';
export 'components/vr_scene.dart';
export 'scene/vr_audio_reactive_360_engine.dart';
export 'ui/vr_spatial_360_painters.dart';

// ============ Utils ============
export 'utils/constants/vr_core_constants.dart';
export 'utils/constants/vr_core_translation_constants.dart';
export 'utils/constants/vr_gaze_constants.dart';
export 'utils/enums/vr_device_capability_tier.dart';
export 'utils/frustum.dart';
export 'utils/vr_math.dart';

// ============ Universal Ecosystem Domain ============
export 'domain/models/vr_universal_quality_budget.dart';
export 'domain/services/vr_universal_ecosystem_scaler.dart';

// ============ Renderer Session Lifecycle ============
export 'session/vr_session.dart';
export 'session/vr_session_host.dart';
export 'session/vr_engine_session_adapter.dart';
