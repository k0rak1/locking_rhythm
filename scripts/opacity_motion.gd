# opacity_motion.gd
# #006 opacity 运动修饰层（extends MotionBase，#006 新增；对齐 #005 scale_motion 结构）。
# 挂载于 Note.motion_opacity。两种模式（二选一，工单 #006 §3 / 契约 v11.3 §12.1）：
#   - CONSTANT  : { "start_alpha": 0.0, "appear_offset": 0.4 } —— 判定前 appear_offset 秒起
#                 线性渐显 start_alpha → 1.0；end 永不为谱面可配置面（miyelai 红线②），
#                 隐含恒为 1.0（判定时刻全不透明）；谱面若传 end 一律忽略并打警告
#   - KEYFRAMES : { "keyframes": [ {"time": 偏移秒, "alpha": 数值}, ... ] } —— time 相对 hit_time
#                 （判定前负、判定后正），多段关键帧（忽明忽暗花活），谱师显式给点
# 采样约定：sample_alpha(time_offset, total_duration) 的 time_offset = current_time - hit_time
# （判定前负、判定后正，与契约 §10.2 三锚点时间偏移口径一致）。
# 判定耦合：无！opacity 是唯一非几何 motion——不参与「收敛到判定点」语义（三收敛 + 一自由，
# miyelai #006 架构审）：keyframes 无 t_hit 硬锚点，仅要求 t_hit 被关键帧区间覆盖 + alpha∈[0,1] 域。
# Q7 谱师手动：默认 opacity=1.0 全满 → 谱师仅特殊音符（如超级大音符）按需配，无 size 联动隐性规则。
# 铁律①：本类只做采样计算，绝不写任何节点的 modulate；唯一写者是 Note.update_transform()。
class_name OpacityMotion
extends MotionBase

const STANDARD_ALPHA := 1.0  # 判定时刻标准不透明度（constant end 隐含值；非判定锚点，纯作者约定）

var start_alpha: float = 1.0    # CONSTANT：渐显起点不透明度（谱师可配置；end 隐含恒 1.0）
var appear_offset: float = 0.0  # CONSTANT：判定前渐显起始偏移（秒，Q4=B 独立于 visible_time）


# 从谱面 motion.opacity 数据构造（工单 #006 §3 谱面格式）：
#   constant : { "start_alpha": 0.0, "appear_offset": 0.4 } —— 平铺（对齐 scale/rotate 既有口径）
#   keyframes: { "keyframes": [ {"time": -0.4, "alpha": 0.0}, {"time": 0.0, "alpha": 1.0} ] }
static func from_dict(data: Dictionary) -> OpacityMotion:
	var m := OpacityMotion.new()
	if data.has("keyframes"):
		m._load_keyframes(data["keyframes"], "alpha")
	else:
		m.mode = Mode.CONSTANT
		m.start_alpha = float(data.get("start_alpha", 1.0))
		m.appear_offset = float(data.get("appear_offset", 0.0))
		if data.has("end"):
			# 红线②：end 非谱面可配置面（隐含恒 1.0），忽略 + 警告（对齐 scale 先例）
			push_warning("[OpacityMotion] constant 模式不接收 end 字段（红线②：end 隐含恒 1.0），已忽略 end=%s" % str(data["end"]))
	return m


# 采样当前不透明度（0-1）。time_offset = current_time - hit_time（判定前负、判定后正）；
# total_duration = 出生→判定飞行时长（秒，constant 渐显进度用，keyframes 不使用）。
# CONSTANT：t_hit − appear_offset 起 start_alpha → 1.0 线性；判定时刻（time_offset=0）恒 1.0；
#           判定前更早 → start_alpha（隐藏段由合成链硬锁 0×x=0 兜底）。
# KEYFRAMES：帧间线性插值 + 端点按首/末段斜率外推（对齐 #004 §4.6：外推不突变、不闪烁）；
#            返回值 clamp 到 [0,1]（域防御，架构审：alpha∈[0,1] clamp+warn）。
func sample_alpha(time_offset: float, total_duration: float = 1.0) -> float:
	if mode == Mode.KEYFRAMES:
		return clampf(_sample_keyframes(time_offset), 0.0, 1.0)
	# CONSTANT：判定前 appear_offset 秒内线性渐显 start_alpha → 1.0
	if time_offset >= 0.0:
		return STANDARD_ALPHA
	if appear_offset <= 0.0:
		return start_alpha  # 域非法（应被 validate_opacity 拒绝）；防御性回落
	var t_start := -appear_offset
	if time_offset <= t_start:
		return start_alpha
	var progress := (time_offset - t_start) / (0.0 - t_start)
	return lerpf(start_alpha, STANDARD_ALPHA, progress)
