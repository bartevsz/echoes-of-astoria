extends RefCounted

## Wspólny budowniczy ragdolla z tabeli kości (ludzie: CharacterAnimator, potwory: MonsterRagdoll). Kapsuła na
## kość, stawy stożkowe, kolizja tylko ze światem (warstwa 9 „ragdoll”, maska 1). Używane przez preload.
## Wpis tabeli: [kość, koniec kapsuły (nazwa kości | Vector3 w osiach kości), promień, wychylenie °, skręt °, …].

const LAYER: int = 1 << 8
const WORLD_MASK: int = 1


## `align_joint`: oś skrętu stożka wzdłuż kości, więc wychylenie liczy się od pozy spoczynkowej.
static func build(skeleton: Skeleton3D, bones: Array, align_joint: bool = false, friction: float = 0.9,
		linear_damp: float = 0.3, angular_damp: float = 2.0) -> PhysicalBoneSimulator3D:
	var sim := PhysicalBoneSimulator3D.new()
	sim.name = "Ragdoll"
	skeleton.add_child(sim)
	for def: Array in bones:
		var bi := skeleton.find_bone(String(def[0]))
		if bi < 0:
			continue
		var dir := Vector3(0.0, 0.2, 0.0)
		if def[1] is Vector3:
			dir = def[1]
		elif String(def[1]) != "":
			var ci := skeleton.find_bone(String(def[1]))
			if ci >= 0:
				dir = skeleton.get_bone_global_rest(bi).basis.inverse() * (skeleton.get_bone_global_rest(ci).origin - skeleton.get_bone_global_rest(bi).origin)
		var half := maxf(dir.length() * 0.5, 0.05)
		var radius := float(def[2])
		var pb := PhysicalBone3D.new()
		pb.name = "PB_" + String(def[0])
		pb.bone_name = String(def[0])
		var up := Vector3.UP if not Vector3.UP.cross(dir).is_zero_approx() else Vector3.BACK
		var body := Transform3D(Basis.looking_at(dir, up), Vector3.ZERO)
		body.origin = body.basis * Vector3(0.0, 0.0, -half)
		pb.body_offset = body
		var joint_basis := Basis(Vector3(0, 0, -1), Vector3(0, 1, 0), Vector3(1, 0, 0)) if align_joint else Basis.IDENTITY
		pb.joint_offset = Transform3D(joint_basis, Vector3(0.0, 0.0, half))
		var swing := float(def[3])
		if swing > 0.0:
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_CONE
			pb.set("joint_constraints/swing_span", swing)
			pb.set("joint_constraints/twist_span", float(def[4]))
		pb.mass = 2.0 + radius * 40.0
		pb.friction = friction
		pb.linear_damp = linear_damp
		pb.angular_damp = angular_damp
		pb.collision_layer = LAYER
		pb.collision_mask = WORLD_MASK
		var cs := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = radius
		cap.height = maxf(half * 2.0 + radius * 2.0 * 0.5, radius * 2.0 + 0.01)
		cs.shape = cap
		cs.transform = Transform3D(Basis(Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)), Vector3.ZERO)
		pb.add_child(cs)
		sim.add_child(pb)
	return sim
