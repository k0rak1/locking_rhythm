# rotation_motion.gd
# #004 rotate 运动修饰层（#005 重构：extends MotionBase 公共骨架，行为零回归）。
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
extends MotionBase

var start_deg: float = -15.0          # CONSTANT：起始角度（锚点直线 A1 端）
var end_deg: float = 15.0             # CONSTANT：终止角度（锚点直线 A3 端）


# 从谱面 motion.rotate 数据构造（工单 §4.1 谱面格式）：
#   constant : { "start_deg": -15, "end_deg": 15 }
#   keyframes: { "keyframes": [ {"time": -0.08, "deg": -15}, {"time": 0.0, "deg": 0.0}, {"time": 0.08, "deg": 15} ] }
static func from_dict(data: Dictionary) -> RotationMotion:
	var m := RotationMotion.new()
	if data.has("keyframes"):
		m._load_keyframes(data["keyframes"], "deg")
	else:
		m.mode = Mode.CONSTANT
		m.start_deg = float(data.get("start_deg", -15.0))
		m.end_deg = float(data.get("end_deg", 15.0))
	return m


# 采样当前角度（度）。time_offset = current_time - hit_time（判定前负、判定后正）。
# CONSTANT：锚点直线插值 + 端点外推（工单 §4.3：constant 起止时间/角度与锚点直线一致，
#           隐含角速度 = (end_deg - start_deg) / 0.16s，标准配置为 187.5°/s）。
# KEYFRAMES：帧间线性插值 + 端点按首/末段斜率外推（#005 起走 MotionBase 公共骨架，
#           工单 §4.6 外推不突变、不闪烁语义不变）。
func sample_angle(time_offset: float) -> float:
	if mode == Mode.KEYFRAMES:
		return _sample_keyframes(time_offset)
	# CONSTANT：三锚点直线（A1=-0.08s/-15° → A3=+0.08s/+15°），线性插值 + 外推
	var slope: float = (end_deg - start_deg) / 0.16
	return start_deg + slope * (time_offset + 0.08)
