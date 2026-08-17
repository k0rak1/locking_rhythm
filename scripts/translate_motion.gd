# translate_motion.gd
# #006 translate motion 化（extends MotionBase，#006 新增；第三个 motion 升级）。
# 挂载于 Note.motion_translate。两种模式（二选一，工单 #006 §4 / 契约 v11.3 §12.2）：
#   - CONSTANT  : { "start_offset": [0, 300] } —— 单段线性飞行；end 永不为谱面可配置面
#                 （miyelai 红线②），隐含恒为 ZERO（判定时刻归位判定点本地原点）；谱面若传
#                 end_offset 一律忽略并打警告
#   - KEYFRAMES : { "keyframes": [ {"time": 偏移秒, "offset": [x, y]}, ... ] } —— time 相对
#                 hit_time（判定前负、判定后正），多段自由轨迹，谱师显式给点
# 采样约定：sample_offset(time_offset, total_duration) 的 time_offset = current_time - hit_time。
# 单硬锚点（miyelai #006 架构审）：|offset(0)| ≤ 1e-3（判定时刻归位判定点），t=0 须被区间覆盖——
# 与 scale 单硬锚点完全同构。收敛对称性：translate position≡0 / rotate θ≡0 / scale size≡1
# 三者判定时刻收敛判定点；opacity 刻意例外（唯一非几何 motion，谱师自由）。
# 默认语义零回归：未配置 motion.translate 时 note 走既有 start_offset→end_offset 分支（零回归）；
# 配置后此处为唯一轨迹来源（end≡ZERO 隐含）。
# 铁律①：本类只做采样计算，绝不写任何节点的 position；唯一写者是 Note.update_transform()。
class_name TranslateMotion
extends MotionBase

const ANCHOR_EPSILON := 1e-3  # 判定时刻偏移容差（px，对齐 scale 1e-3 口径）

var start_offset: Vector2 = Vector2(0, 300)  # CONSTANT：起始偏移（谱师可配置；end 隐含恒 ZERO）


# 从谱面 motion.translate 数据构造（工单 #006 §4 谱面格式）：
#   constant : { "start_offset": [0, 300] } —— 平铺（对齐 scale/rotate 既有口径）
#   keyframes: { "keyframes": [ {"time": -1.5, "offset": [0, 300]}, {"time": 0.0, "offset": [0, 0]} ] }
static func from_dict(data: Dictionary) -> TranslateMotion:
	var m := TranslateMotion.new()
	if data.has("keyframes"):
		m._load_keyframes_v2(data["keyframes"], "offset")
	else:
		m.mode = Mode.CONSTANT
		m.start_offset = _to_vec2(data.get("start_offset", [0, 300]), "constant.start_offset")
		if data.has("end_offset") or data.has("end"):
			# 红线②：end 非谱面可配置面（隐含恒 ZERO），忽略 + 警告（对齐 scale/opacity 先例）
			push_warning("[TranslateMotion] constant 模式不接收 end 字段（红线②：end 隐含恒 [0,0]），已忽略")
	return m


# 采样当前偏移（Vector2，本地坐标——判定点父级变换由场景树父子链叠加，此处只写本地偏移，#002 语义）。
# time_offset = current_time - hit_time（判定前负、判定后正）；total_duration = 出生→判定飞行时长
# （秒，constant 线性进度用，keyframes 不使用）。
# CONSTANT：[t_spawn, t_hit] 线性 start_offset → ZERO（恒定速度飞行 = 现状逐点等价）。
# KEYFRAMES：帧间线性插值 + 端点按首/末段斜率外推（Vector2 版，与 float 版 interp_keyframes 同构）。
func sample_offset(time_offset: float, total_duration: float = 1.0) -> Vector2:
	if mode == Mode.KEYFRAMES:
		return MotionBase.interp_keyframes_v2(_keyframes, time_offset)
	# CONSTANT：time_offset 判定前为负 → time_to_hit 为正；progress 0(出生) → 1(判定)
	var time_to_hit := -time_offset
	var progress := 1.0 - clampf(time_to_hit / maxf(total_duration, 0.001), 0.0, 1.0)
	return start_offset.lerp(Vector2.ZERO, progress)


# 载入 Vector2 关键帧（value_field = "offset"）；内部表示复用基类 _keyframes（"value" 为 Vector2）。
func _load_keyframes_v2(frames: Array, value_field: String) -> void:
	mode = Mode.KEYFRAMES
	_keyframes.clear()
	for kf in frames:
		if typeof(kf) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = kf
		_keyframes.append({
			"time": float(d.get("time", 0.0)),
			"value": _to_vec2(d.get(value_field, []), "%s[]" % value_field),
		})
	_keyframes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["time"]) < float(b["time"]))


static func _to_vec2(value: Variant, field_name: String) -> Vector2:
	if value is Vector2:
		return value
	if value is Array:
		var arr: Array = value
		if arr.size() >= 2:
			return Vector2(float(arr[0]), float(arr[1]))
	push_warning("[TranslateMotion] %s 需要 [x, y] 数组或 Vector2，收到 %s——回落 ZERO" % [field_name, str(value)])
	return Vector2.ZERO
