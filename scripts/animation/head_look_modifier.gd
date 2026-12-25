class_name HeadLookModifier
extends SkeletonModifier3D

## Proceduralne kierowanie głowy i szyi na cel (22.12, system zachowań): przeciwnik, źródło hałasu,
## sojusznik przy powitaniu. Działa po animacji, dokłada obrót względem kierunku ciała (nie względem
## bieżącej pozy głowy), więc nie kumuluje się z klatki na klatkę. Kąty ograniczone (max_yaw_deg,
## max_pitch_deg), obrót dzielony między szyję (neck_share) i głowę. Wagę (influence) wygładza
## CharacterAnimator. Tylko postacie oglądane z zewnątrz (third_person) — gracz FPP ma ukrytą głowę
## (HeadHiderModifier) i nie dostaje tego modyfikatora.

@export var neck_bone: StringName = &"Neck"
@export var head_bone: StringName = &"Head"
# TODO(blocker: B33): zakresy obrotu głowy i podział szyja/głowa.
@export var max_yaw_deg: float = 70.0
@export var max_pitch_deg: float = 35.0
@export var neck_share: float = 0.4

## Cel w świecie i kierunek ciała (świat): ustawiane przez CharacterAnimator.
var target_world: Vector3 = Vector3.ZERO
var body_forward_world: Vector3 = Vector3.FORWARD
## Ostatnio zastosowane kąty (diagnostyka, testy).
var applied_yaw: float = 0.0
var applied_pitch: float = 0.0

var _neck_idx: int = -2
var _head_idx: int = -2


func _process_modification() -> void:
	var skel := get_skeleton()
	if skel == null:
		return
	if _neck_idx == -2:
		_neck_idx = skel.find_bone(String(neck_bone))
		_head_idx = skel.find_bone(String(head_bone))
	if _head_idx < 0:
		return
	var inv := skel.global_transform.affine_inverse()
	var inv_basis := skel.global_transform.basis.orthonormalized().inverse()
	var fwd := (inv_basis * body_forward_world).normalized()
	var up := (inv_basis * Vector3.UP).normalized()
	fwd = (fwd - up * fwd.dot(up)).normalized()
	if fwd.length_squared() < 0.5:
		return
	var head_pose := skel.get_bone_global_pose(_head_idx)
	var to := inv * target_world - head_pose.origin
	if to.length_squared() < 0.0001:
		return
	to = to.normalized()
	var flat := to - up * to.dot(up)
	var yaw := 0.0
	if flat.length_squared() > 0.000001:
		yaw = fwd.signed_angle_to(flat.normalized(), up)
	var pitch := asin(clampf(to.dot(up), -1.0, 1.0))
	yaw = clampf(yaw, -deg_to_rad(max_yaw_deg), deg_to_rad(max_yaw_deg))
	pitch = clampf(pitch, -deg_to_rad(max_pitch_deg), deg_to_rad(max_pitch_deg))
	applied_yaw = yaw
	applied_pitch = pitch
	var yawed := fwd.rotated(up, yaw)
	var desired := (yawed * cos(pitch) + up * sin(pitch)).normalized()
	var full := Quaternion(fwd, desired)
	if _neck_idx >= 0:
		_apply_share(skel, _neck_idx, full, neck_share)
		_apply_share(skel, _head_idx, full, 1.0 - neck_share)
	else:
		_apply_share(skel, _head_idx, full, 1.0)


## Obraca kość o część (share) pełnego obrotu full w przestrzeni szkieletu.
func _apply_share(skel: Skeleton3D, idx: int, full: Quaternion, share: float) -> void:
	var g := skel.get_bone_global_pose(idx)
	var new_basis := Basis(Quaternion.IDENTITY.slerp(full, share)) * g.basis.orthonormalized()
	var parent := skel.get_bone_parent(idx)
	var parent_basis := skel.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
	skel.set_bone_pose_rotation(idx, (parent_basis.inverse() * new_basis).get_rotation_quaternion())
