# anchor_validator.gd
# #004 锚点硬校验器（工单 §4.3 / 契约 v11.1 §10.2）。
# 校验时机：load_chart 解析层一次性（新格式 type="tap"/"hold"/"touch" + motion.rotate 走校验；
#           旧格式 type="rotate" 兼容迁移路径豁免——工单 §4.1「旧谱面零迁移成本」）。
# 运行时零开销：本类无任何 hook 进 update 循环。
# 失败策略：按音符拒绝加载（跳过该音符），不整谱拒绝；错误信息由调用方带 time 与偏差量打印。
#
# 三锚点（时间偏移相对 hit_time）：
#   A1 = hit_time − 80ms → −15°
#   A2 = hit_time        →   0°
#   A3 = hit_time + 80ms → +15°
# 隐含约束：锚点间基准角速度 187.5°/s（15° ÷ 0.08s）；中间段转速自由无上限（Q5 定案，不校验角速度）。
#
# 容差（Q5 定案，colucky 确认）：
#   - keyframes 模式：构造性精确经过三锚点（锚点为关键帧上的点或由关键帧线性插值精确重现），容差 1e-3°
#   - constant 模式：start_deg/end_deg 与锚点直线吻合（起止时间隐含 ±80ms，数据层无时间字段），容差 0.5°
class_name AnchorValidator
extends RefCounted

const A1_TIME := -0.08
const A2_TIME := 0.0
const A3_TIME := 0.08
const A1_DEG := -15.0
const A2_DEG := 0.0
const A3_DEG := 15.0
const KF_ANGLE_TOL := 1e-3   # keyframes 角度容差（°）
const CONST_ANGLE_TOL := 0.5 # constant 角度容差（°）


# 校验 motion.rotate 数据（工单 §4.1 谱面格式）。返回 true = 通过。
static func validate_rotate(motion: Dictionary) -> bool:
	if motion.has("keyframes"):
		var frames_raw: Array = motion.get("keyframes", [])
		return _validate_keyframes(frames_raw)
	return _validate_constant(motion)


# constant：start_deg ≈ A1(-15°)、end_deg ≈ A3(+15°)，容差 0.5°
static func _validate_constant(m: Dictionary) -> bool:
	var start_deg := float(m.get("start_deg", A1_DEG))
	var end_deg := float(m.get("end_deg", A3_DEG))
	if absf(start_deg - A1_DEG) > CONST_ANGLE_TOL:
		return false
	if absf(end_deg - A3_DEG) > CONST_ANGLE_TOL:
		return false
	return true


# keyframes：帧数 ≥ 2；对每个锚点时刻用关键帧线性插值求角度，与锚点角度差 ≤ 1e-3°（构造性精确重现）
static func _validate_keyframes(frames_raw: Array) -> bool:
	if frames_raw.size() < 2:
		return false
	var frames: Array = []
	for f in frames_raw:
		frames.append({
			"time": float(f.get("time", 0.0)),
			"deg": float(f.get("deg", 0.0)),
		})
	frames.sort_custom(func(a, b): return a["time"] < b["time"])
	var anchors := [[A1_TIME, A1_DEG], [A2_TIME, A2_DEG], [A3_TIME, A3_DEG]]
	for anchor in anchors:
		var angle := _interp(frames, float(anchor[0]))
		if absf(angle - anchor[1]) > KF_ANGLE_TOL:
			return false
	return true


# 关键帧线性插值（端点返回端点值；锚点检查用的就是该插值语义）
static func _interp(frames: Array, t: float) -> float:
	if t <= float(frames[0]["time"]):
		return float(frames[0]["deg"])
	if t >= float(frames[-1]["time"]):
		return float(frames[-1]["deg"])
	for i in range(frames.size() - 1):
		var a: Dictionary = frames[i]
		var b: Dictionary = frames[i + 1]
		if t >= a["time"] and t <= b["time"]:
			var k: float = (t - float(a["time"])) / maxf(float(b["time"]) - float(a["time"]), 1e-9)
			return lerpf(float(a["deg"]), float(b["deg"]), k)
	return float(frames[-1]["deg"])


# ============================================================
# #005 scale 单硬锚点校验（Q3 定案：start/end 自由、仅锁判定时刻）
# ============================================================
# 单硬锚点（契约 v11.2 §11.5）：判定时刻（time_offset=0）插值 size ≈ 1.0 ± 1e-3。
# - constant 模式：end 隐含恒 1.0（红线②，非谱面可配置面）→ 构造性恒通过，仅校验结构
# - keyframes 模式：帧数 ≥ 2；0ms 帧必须存在或由帧插值精确重现 1.0（±1e-3，对齐 rotate 口径）
# 校验时机：load_chart 解析层一次性；失败 → 按音符拒绝加载（不整谱拒绝，同 #004）
const SCALE_TOL := 1e-3   # scale 判定时刻大小容差（对齐 rotate keyframes 1e-3° 口径）


# 校验 motion.scale 数据（工单 §4.1 谱面格式）。返回 true = 通过。
static func validate_scale(motion: Dictionary) -> bool:
	if motion.has("keyframes"):
		var frames_raw: Array = motion.get("keyframes", [])
		return _validate_scale_keyframes(frames_raw)
	# constant：start 自由（>1 创作空间不校验）、end 隐含恒 1.0 → 构造性恒成立
	return true


# keyframes：帧数 ≥ 2；判定时刻（t=0）插值 size 与 1.0 差 ≤ 1e-3（0ms 帧显式或由插值精确重现）
static func _validate_scale_keyframes(frames_raw: Array) -> bool:
	if frames_raw.size() < 2:
		return false
	var frames: Array[Dictionary] = []
	for f in frames_raw:
		if typeof(f) != TYPE_DICTIONARY:
			return false
		var d: Dictionary = f
		frames.append({
			"time": float(d.get("time", 0.0)),
			"value": float(d.get("size", 0.0)),
		})
	frames.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["time"]) < float(b["time"]))
	var size_at_zero := _interp_scale(frames, 0.0)
	return absf(size_at_zero - 1.0) <= SCALE_TOL


# scale 关键帧插值（端点返回端点值，clamp 语义——与 #004 rotate 校验 _interp 一致；
# 0ms 帧缺失时取首帧值，首帧 ≠1.0 即拒绝 = 等价于要求 0ms 帧存在或由插值精确重现）
static func _interp_scale(frames: Array[Dictionary], t: float) -> float:
	if t <= float(frames[0]["time"]):
		return float(frames[0]["value"])
	if t >= float(frames[-1]["time"]):
		return float(frames[-1]["value"])
	for i in range(frames.size() - 1):
		var a: Dictionary = frames[i]
		var b: Dictionary = frames[i + 1]
		if t >= float(a["time"]) and t <= float(b["time"]):
			var k: float = (t - float(a["time"])) / maxf(float(b["time"]) - float(a["time"]), 1e-9)
			return lerpf(float(a["value"]), float(b["value"]), k)
	return float(frames[-1]["value"])


# ============================================================
# #006 opacity / translate 校验（契约 v11.3 §12.1.5 / §12.2.3）
# ============================================================
# opacity：无 t_hit 硬锚点（唯一非几何 motion，不参与「收敛到判定点」语义——三收敛 + 一自由）。
#   constant → appear_offset > 0（≤0 无意义拒绝）+ start_alpha ∈ [0,1]（域约束）；
#   keyframes → 帧数 ≥ 2 + t=0 被关键帧区间覆盖（无值硬锚点）；alpha 值域超界 → clamp+warn（不拒绝）
# translate：单硬锚点（与 scale 同构）——判定时刻 |offset(0)| ≤ 1e-3 且 t=0 须被区间覆盖；
#   constant 构造性恒通过（end≡ZERO 隐含，红线②）
const TRANSLATE_TOL := 1e-3  # translate 判定时刻偏移容差（px，对齐 scale 1e-3 口径）


# 校验 motion.opacity 数据（工单 #006 §3 谱面格式）。返回 true = 通过。
static func validate_opacity(motion: Dictionary) -> bool:
	if motion.has("keyframes"):
		var frames_raw: Array = motion.get("keyframes", [])
		return _validate_opacity_keyframes(frames_raw)
	# constant：平铺格式（对齐 scale/rotate 既有口径，scale 的 {"start": 2.0} 先例）；
	# appear_offset > 0（≤0 无意义）；start_alpha ∈ [0,1]（域约束）
	var ao := float(motion.get("appear_offset", 0.0))
	if ao <= 0.0:
		return false
	var sa := float(motion.get("start_alpha", 1.0))
	return sa >= 0.0 and sa <= 1.0


# opacity keyframes：帧数 ≥ 2；t=0 须被区间覆盖（无值硬锚点，仅覆盖要求）；
# alpha 值域超界 [0,1] → push_warning 不拒绝（采样时 clamp 兜底）
static func _validate_opacity_keyframes(frames_raw: Array) -> bool:
	if frames_raw.size() < 2:
		return false
	var frames: Array[Dictionary] = []
	for f in frames_raw:
		if typeof(f) != TYPE_DICTIONARY:
			return false
		var d: Dictionary = f
		var a := float(d.get("alpha", 1.0))
		if a < 0.0 or a > 1.0:
			push_warning("[AnchorValidator] opacity keyframe alpha=%.3f 越界 [0,1]，采样时 clamp（不拒绝）" % a)
		frames.append({
			"time": float(d.get("time", 0.0)),
			"value": a,
		})
	frames.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["time"]) < float(b["time"]))
	return float(frames[0]["time"]) <= 0.0 and float(frames[-1]["time"]) >= 0.0


# 校验 motion.translate 数据（工单 #006 §4 谱面格式）。返回 true = 通过。
static func validate_translate(motion: Dictionary) -> bool:
	if motion.has("keyframes"):
		var frames_raw: Array = motion.get("keyframes", [])
		return _validate_translate_keyframes(frames_raw)
	# constant：start_offset 自由、end≡ZERO 隐含（红线②）→ 构造性恒通过（结构已由 from_dict 保证）
	return true


# translate keyframes：帧数 ≥ 2；t=0 须被区间覆盖；判定时刻 offset ≈ ZERO（1e-3，与 scale 单硬锚点同构）
static func _validate_translate_keyframes(frames_raw: Array) -> bool:
	if frames_raw.size() < 2:
		return false
	var frames: Array[Dictionary] = []
	for f in frames_raw:
		if typeof(f) != TYPE_DICTIONARY:
			return false
		var d: Dictionary = f
		frames.append({
			"time": float(d.get("time", 0.0)),
			"value": _to_vec2(d.get("offset", []), "translate keyframes"),
		})
	frames.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["time"]) < float(b["time"]))
	# 硬锚点 1：t=0 须被区间覆盖
	if float(frames[0]["time"]) > 0.0 or float(frames[-1]["time"]) < 0.0:
		return false
	# 硬锚点 2：判定时刻 offset ≈ ZERO（1e-3）
	var off_at_zero := _interp_v2(frames, 0.0)
	return off_at_zero.distance_to(Vector2.ZERO) <= TRANSLATE_TOL


# Vector2 关键帧插值（端点返回端点值，clamp 语义——与 _interp_scale 同构；校验用）
static func _interp_v2(frames: Array[Dictionary], t: float) -> Vector2:
	if t <= float(frames[0]["time"]):
		return frames[0]["value"] as Vector2
	if t >= float(frames[-1]["time"]):
		return frames[-1]["value"] as Vector2
	for i in range(frames.size() - 1):
		var a: Dictionary = frames[i]
		var b: Dictionary = frames[i + 1]
		if t >= float(a["time"]) and t <= float(b["time"]):
			var k: float = (t - float(a["time"])) / maxf(float(b["time"]) - float(a["time"]), 1e-9)
			return (a["value"] as Vector2).lerp(b["value"] as Vector2, k)
	return frames[-1]["value"] as Vector2


static func _to_vec2(value: Variant, field_name: String) -> Vector2:
	if value is Vector2:
		return value
	if value is Array:
		var arr: Array = value
		if arr.size() >= 2:
			return Vector2(float(arr[0]), float(arr[1]))
	push_warning("[AnchorValidator] %s 需要 [x, y] 数组或 Vector2，收到 %s——回落 ZERO" % [field_name, str(value)])
	return Vector2.ZERO
