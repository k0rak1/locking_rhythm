# scale_motion.gd
# #005 scale 运动修饰层（extends MotionBase，#005 新增；对齐 #004 rotation_motion 结构）。
# 挂载于 Note.motion_scale。两种模式（二选一，工单 §4.1/§4.2 / 契约 v11.2 §11.1）：
#   - CONSTANT  : { "start": 2.0 } —— 单段线性缩放；end 永不为谱面可配置面（miyelai 红线②），
#                 隐含恒为 1.0（标准大小 = 判定时刻）；谱面若传 end 一律忽略并打警告
#   - KEYFRAMES : { "keyframes": [ {"time": 偏移秒, "size": 数值}, ... ] } —— time 相对 hit_time
#                 （判定前负、判定后正），多段关键帧（自由曲线），谱师显式给点
# 采样约定：sample_size(time_offset, total_duration) 的 time_offset = current_time - hit_time
# （判定前负、判定后正，与契约 §10.2 三锚点时间偏移口径一致）；判定时刻（time_offset=0）
# 恒返回 1.0（单硬锚点 A2，Q3 定案：start 自由不校验、仅锁判定时刻）。
# 方向（Q7 定案）：由大变小——start 大（>1，谱师创作空间）→ 判定时刻归位 1.0（「校准」感）。
# 铁律①：本类只做采样计算，绝不写任何节点的 transform；变换唯一写者是 Note.update_transform()。
class_name ScaleMotion
extends MotionBase

const STANDARD_SIZE := 1.0   # 判定时刻标准大小（单硬锚点 A2；视觉时钟核心）

var start_size: float = 2.0  # CONSTANT：起始大小（谱师可配置，>1 创作空间；end 隐含恒 1.0）


# 从谱面 motion.scale 数据构造（工单 §4.1 谱面格式）：
#   constant : { "start": 2.0 }
#   keyframes: { "keyframes": [ {"time": -0.5, "size": 2.0}, {"time": 0.0, "size": 1.0} ] }
static func from_dict(data: Dictionary) -> ScaleMotion:
	var m := ScaleMotion.new()
	if data.has("keyframes"):
		m._load_keyframes(data["keyframes"], "size")
	else:
		m.mode = Mode.CONSTANT
		m.start_size = float(data.get("start", 2.0))
		if data.has("end"):
			# 红线②：end 非谱面可配置面（隐含恒 1.0），忽略 + 警告
			push_warning("[ScaleMotion] constant 模式不接收 end 字段（红线②：end 隐含恒 1.0），已忽略 end=%s" % str(data["end"]))
	return m


# 采样当前大小（倍数）。time_offset = current_time - hit_time（判定前负、判定后正）；
# total_duration = 出生→判定飞行时长（秒，constant 线性进度用，keyframes 不使用）。
# CONSTANT：start → 1.0 线性（由大变小校准，Q7 定案）；判定时刻恒 1.0。
# KEYFRAMES：帧间线性插值 + 端点按首/末段斜率外推（对齐 #004 §4.6：外推不突变、不闪烁）。
func sample_size(time_offset: float, total_duration: float = 1.0) -> float:
	if mode == Mode.KEYFRAMES:
		return _sample_keyframes(time_offset)
	# CONSTANT：time_offset 判定前为负 → time_to_hit 为正；progress 0(出生) → 1(判定)
	# 出生（time_offset=-duration）→ progress 0 → size=start；判定（time_offset=0）→ progress 1 → size=1.0
	var time_to_hit := -time_offset
	var progress := 1.0 - clampf(time_to_hit / maxf(total_duration, 0.001), 0.0, 1.0)
	return lerpf(start_size, STANDARD_SIZE, progress)
