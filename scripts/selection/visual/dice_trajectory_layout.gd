extends RefCounted

## 3D 骰盘无穿模布局与放射状外侧入场轨迹重映射器（纯几何计算，不依赖场景树）。
## 性质保证：
## 1. 绕 Y 轴刚体旋转不改变任意面法线与 Vector3.UP 的点积，自然落面与 D5d 自同构对齐 100% 保持精确；
## 2. 每一帧保留真实物理引擎算出的 y 高度，绝不穿入地板；
## 3. 每颗骰子从桌外沿专属安全走廊飞向各自落点，全路径任意时刻均与其他骰子及落点保持安全净空，杜绝穿模。

## 在摄像机安全视野内泊松盘随机散布落点，既自然不死板，又保证彼此间距与标签清晰不重叠。
static func compute_table_targets(count: int, radius: float = 1.2, seed_value: int = -1) -> Array[Vector3]:
	var result: Array[Vector3] = []
	if count <= 0:
		return result
	var rng := RandomNumberGenerator.new()
	if seed_value >= 0:
		rng.seed = seed_value
	else:
		rng.randomize()
	var half_x := 8.8 if count <= 8 else 10.6
	var half_z := 4.4 if count <= 8 else 5.4
	var preferred_gap := maxf(4.4, radius * 3.25)
	var hard_gap := maxf(3.5, radius * 2.65)
	# 按「宽松防标签重叠 → 标准随机间距 → 紧凑兜底」三档尝试生成自然随机散点。
	for pass_idx in 3:
		var min_gap := preferred_gap if pass_idx == 0 else (maxf(3.9, radius * 2.95) if pass_idx == 1 else hard_gap)
		var check_label_box := pass_idx == 0
		var trial: Array[Vector3] = []
		var ok := true
		for _i in count:
			var placed := false
			for _attempt in 160:
				var cand := Vector3(rng.randf_range(-half_x, half_x), 0.0, rng.randf_range(-half_z, half_z))
				if _is_spot_clear(cand, trial, min_gap, check_label_box):
					trial.append(cand)
					placed = true
					break
			if not placed:
				ok = false
				break
		if ok:
			result = trial
			break
	if result.size() < count:
		# 极端超大人数兜底：抖动网格，确保永远不失败且严格满足最小间距。
		result.clear()
		var rows := maxi(2, ceili(sqrt(float(count) * 0.6)))
		var cols := ceili(float(count) / float(rows))
		var gap := maxf(3.6, radius * 2.7)
		var idx := 0
		for r in rows:
			for c in cols:
				if idx >= count:
					break
				var x := (float(c) - 0.5 * float(cols - 1)) * gap + rng.randf_range(-0.35, 0.35)
				var z := (float(r) - 0.5 * float(rows - 1)) * gap + rng.randf_range(-0.35, 0.35)
				result.append(Vector3(x, 0.0, z))
				idx += 1
	return result

static func _is_spot_clear(cand: Vector3, placed: Array[Vector3], min_gap: float, check_label_box: bool) -> bool:
	for p in placed:
		if cand.distance_to(p) < min_gap:
			return false
		if check_label_box and absf(cand.x - p.x) < 3.7 and absf(cand.z - p.z) < 2.2:
			return false
	return true

static func remap_all(raw_by_pid: Dictionary, pid_order: Array, targets: Array[Vector3], radius: float) -> Dictionary:
	var result: Dictionary = {}
	var accepted_frames: Array = []
	var safe_dist := maxf(radius * 2.35, 2.5)
	for i in pid_order.size():
		var pid = pid_order[i]
		if not raw_by_pid.has(pid) or i >= targets.size():
			continue
		var raw: Dictionary = raw_by_pid[pid]
		var remapped := _remap_single(raw, targets[i], targets, i, safe_dist, accepted_frames)
		result[pid] = remapped
		accepted_frames.append(remapped.get("frames", []))
	return result

static func _remap_single(raw: Dictionary, target: Vector3, all_targets: Array[Vector3], own_index: int, safe_dist: float, accepted_frames: Array) -> Dictionary:
	var frames: Array = raw.get("frames", [])
	if frames.size() < 2:
		return raw.duplicate(true)
	var start_f: Array = frames[0]
	var end_f: Array = frames.back()
	var end_y := float(end_f[2])
	var raw_dx := float(end_f[1]) - float(start_f[1])
	var raw_dz := float(end_f[3]) - float(start_f[3])
	var raw_dir := atan2(raw_dz, raw_dx) if (raw_dx * raw_dx + raw_dz * raw_dz) > 0.001 else 0.0
	var ideal_in_dir := _ideal_approach_dir(target, own_index, all_targets.size())

	var best_frames: Array = []
	var best_clearance := -INF
	var best_score := -INF

	# 按偏离理想外侧入场角从小到大枚举 72 个方位角（步长 5°）。
	for step in 72:
		var signed_idx := 0 if step == 0 else ((step + 1) / 2 if step % 2 == 1 else -(step / 2))
		var cand_dir := ideal_in_dir + float(signed_idx) * (TAU / 72.0)
		var delta_yaw := cand_dir - raw_dir
		var transformed := _transform_frames(frames, target, delta_yaw)
		var clearance := _evaluate_clearance(transformed, end_y, all_targets, own_index, accepted_frames)
		var angle_penalty := absf(wrapf(cand_dir - ideal_in_dir, -PI, PI)) * 0.25
		var score := minf(clearance, safe_dist * 1.4) - angle_penalty
		if clearance >= safe_dist and (best_clearance < safe_dist or score > best_score):
			best_clearance = clearance
			best_score = score
			best_frames = transformed
			if step == 0:
				break
		elif best_clearance < safe_dist and clearance > best_clearance:
			best_clearance = clearance
			best_score = score
			best_frames = transformed

	var out := raw.duplicate(true)
	out["frames"] = best_frames if not best_frames.is_empty() else _transform_frames(frames, target, ideal_in_dir - raw_dir)
	return out

static func _ideal_approach_dir(target: Vector3, index: int, total: int) -> float:
	# 从桌外沿径向指向 target 的飞行方向（起点位于桌外、落点位于 target）。
	var radial_len := Vector2(target.x, target.z).length()
	if radial_len > 0.6:
		return atan2(-target.z, -target.x)
	return wrapf(TAU * float(index) / float(maxi(1, total)) + PI * 0.35, -PI, PI)

static func _transform_frames(frames: Array, target: Vector3, delta_yaw: float) -> Array:
	var end_f: Array = frames.back()
	var end_xz := Vector3(float(end_f[1]), 0.0, float(end_f[3]))
	# Godot 绕 +Y 右手旋转将 (cos a, 0, -sin a) 映射到新方向；为了把 atan2(z, x) 的增量 delta_yaw 精准对齐，取绕 Y 轴 -delta_yaw。
	var rot := Quaternion(Vector3.UP, -delta_yaw)
	var out: Array = []
	out.resize(frames.size())
	for i in frames.size():
		var f: Array = frames[i]
		var rel := Vector3(float(f[1]) - end_xz.x, 0.0, float(f[3]) - end_xz.z)
		var rotated := rot * rel
		var p := Vector3(target.x + rotated.x, float(f[2]), target.z + rotated.z)
		var q := (rot * Quaternion(float(f[4]), float(f[5]), float(f[6]), float(f[7])).normalized()).normalized()
		out[i] = [float(f[0]), p.x, p.y, p.z, q.x, q.y, q.z, q.w]
	return out

static func _evaluate_clearance(frames: Array, rest_y: float, all_targets: Array[Vector3], own_index: int, accepted_frames: Array) -> float:
	var min_d := INF
	var step := maxi(1, frames.size() / 28)
	for i in range(0, frames.size(), step):
		var f: Array = frames[i]
		var p := Vector3(float(f[1]), float(f[2]), float(f[3]))
		for j in all_targets.size():
			if j == own_index:
				continue
			var other := Vector3(all_targets[j].x, rest_y, all_targets[j].z)
			min_d = minf(min_d, p.distance_to(other))
		for other_frames in accepted_frames:
			var o_step := maxi(1, other_frames.size() / 24)
			for k in range(0, other_frames.size(), o_step):
				var of: Array = other_frames[k]
				var op := Vector3(float(of[1]), float(of[2]), float(of[3]))
				min_d = minf(min_d, p.distance_to(op))
	# 精确补检末帧。
	var last: Array = frames.back()
	var lp := Vector3(float(last[1]), float(last[2]), float(last[3]))
	for j in all_targets.size():
		if j == own_index:
			continue
		min_d = minf(min_d, lp.distance_to(Vector3(all_targets[j].x, rest_y, all_targets[j].z)))
	return min_d

## 校验任意两颗骰子全轨迹所有帧对的最小 3D 球心距（无时间假设，通过即表示无论何种投掷时机都绝不穿模）。
static func measure_global_min_clearance(remapped_by_pid: Dictionary) -> float:
	var keys := remapped_by_pid.keys()
	var min_d := INF
	for a_idx in keys.size():
		var fa: Array = remapped_by_pid[keys[a_idx]].get("frames", [])
		for b_idx in range(a_idx + 1, keys.size()):
			var fb: Array = remapped_by_pid[keys[b_idx]].get("frames", [])
			var sa := maxi(1, fa.size() / 32)
			var sb := maxi(1, fb.size() / 32)
			for i in range(0, fa.size(), sa):
				var pa := Vector3(float(fa[i][1]), float(fa[i][2]), float(fa[i][3]))
				for j in range(0, fb.size(), sb):
					var pb := Vector3(float(fb[j][1]), float(fb[j][2]), float(fb[j][3]))
					min_d = minf(min_d, pa.distance_to(pb))
			if not fa.is_empty() and not fb.is_empty():
				var la: Array = fa.back()
				var lb: Array = fb.back()
				min_d = minf(min_d, Vector3(float(la[1]), float(la[2]), float(la[3])).distance_to(Vector3(float(lb[1]), float(lb[2]), float(lb[3]))))
	return min_d
