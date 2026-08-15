# rotation_motion.gd
# #004 rotate 运动修饰层 —— 轻量数据对象（非节点，miyelai 架构审 Q2 定案：RefCounted）。
# 挂载于 Note.motion_rotation。两种模式（二选一，工单 §4.2 / 契约 v11.1 §10.1）：
#   - CONSTANT  : start_deg / end_deg —— 单段线性旋转，起止时间隐含三锚点直线
#                 （A1=-80ms→-15°、A2=0ms→0°、A3=+80ms→+15°）；旧 start_rotation/end_rotation 迁移至此
#   - KEYFRAMES : keyframes: Array[Dictionary]（{time, deg}，time 为相对 hit_time 的时间偏移秒，判定前负）
#                 多段关键帧（大风车/复杂曲线），谱师显式给点
# 采样约定：sample_angle(time_offset) 的 time_offset = current_time - hit_time（判定前负、判定后正，
# 与契约 §10.2 三锚点时间偏移口径一致）；判定时刻（time_offset=0）恒返回 0°（锚点 A2）。
# 铁律①：本类只做角度采样计算，绝不写任何节点的 transform；变换唯一写者是 Note.update_transform()。
# Q6：note 是判定点子节点，父级 Transform2D 旋转自动叠加；本类/note 禁读父级（零耦合）。
class_name RotationMotion
extends RefCounted

enum Mode { CONSTANT, KEYFRAMES }

var mode: int = Mode.CONSTANT
var start_deg: float = -15.0          # CONSTANT：起始角度（锚点直线 A1 端）
var end_deg: float = 15.0             # CONSTANT：终止角度（锚点直线 A3 端）
var keyframes: Array[Dictionary] = [] # KEYFRAMES：[{time, deg}]，time 相对 hit_time（秒），已按 time 升序


# 从谱面 motion.rotate 数据构造（工单 §4.1 谱面格式）：
#   constant : { "start_deg": -15, "end_deg": 15 }
#   keyframes: { "keyframes": [ {"time": -0.08, "deg": -15}, {"time": 0.0, "deg": 0.0}, {"time": 0.08, "deg": 15} ] }
static func from_dict(data: Dictionary) -> RotationMotion:
	var m := RotationMotion.new()
	if data.has("keyframes"):
		m.mode = Mode.KEYFRAMES
		for kf in data["keyframes"]:
			m.keyframes.append({
				"time": float(kf.get("time", 0.0)),
				"deg": float(kf.get("deg", 0.0)),
			})
		# 统一为 time 升序（判定前负 → 判定时刻 0 → 判定后正）
		m.keyframes.sort_custom(func(a, b): return a["time"] < b["time"])
	else:
		m.mode = Mode.CONSTANT
		m.start_deg = float(data.get("start_deg", -15.0))
		m.end_deg = float(data.get("end_deg", 15.0))
	return m


# 采样当前角度（度）。time_offset = current_time - hit_time（判定前负、判定后正）。
# CONSTANT：锚点直线插值 + 端点外推（工单 §4.3：constant 起止时间/角度与锚点直线一致，
#           隐含角速度 = (end_deg - start_deg) / 0.16s，标准配置为 187.5°/s）。
# KEYFRAMES：帧间线性插值 + 端点按首/末段斜率外推（工单 §4.6：外推不突变、不闪烁）。
func sample_angle(time_offset: float) -> float:
	if mode == Mode.KEYFRAMES:
		return _sample_keyframes(time_offset)
	# CONSTANT：三锚点直线（A1=-0.08s/-15° → A3=+0.08s/+15°），线性插值 + 外推
	var slope := (end_deg - start_deg) / 0.16
	return start_deg + slope * (time_offset + 0.08)


func _sample_keyframes(time_offset: float) -> float:
	if keyframes.is_empty():
		return 0.0
	var first: Dictionary = keyframes[0]
	var last: Dictionary = keyframes[-1]
	if time_offset <= first["time"]:
		if keyframes.size() >= 2:
			var slope: float = (float(keyframes[1]["deg"]) - float(first["deg"])) / maxf(float(keyframes[1]["time"]) - float(first["time"]), 1e-9)
			return float(first["deg"]) + slope * (time_offset - float(first["time"]))
		return float(first["deg"])
	if time_offset >= last["time"]:
		if keyframes.size() >= 2:
			var slope: float = (float(last["deg"]) - float(keyframes[-2]["deg"])) / maxf(float(last["time"]) - float(keyframes[-2]["time"]), 1e-9)
			return float(last["deg"]) + slope * (time_offset - float(last["time"]))
		return float(last["deg"])
	for i in range(keyframes.size() - 1):
		var a: Dictionary = keyframes[i]
		var b: Dictionary = keyframes[i + 1]
		if time_offset >= a["time"] and time_offset <= b["time"]:
			var k: float = (time_offset - float(a["time"])) / maxf(float(b["time"]) - float(a["time"]), 1e-9)
			return lerpf(float(a["deg"]), float(b["deg"]), k)
	return float(last["deg"])
