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
