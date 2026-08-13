# judge_point.gd
# #003 第二批改造：判定已全部上收 JudgmentArbiter，本类退化为
# 「视觉 + 音符数据容器」：
#   - 保留：判定点可视化 / 关键帧动画 / current_notes / update_notes（音符变换唯一驱动）
#   - 新增：has_judgeable_notes（触点归属查询）/ forward_judgment（判定结果转发）
#   - 移除：press_count / pending_note / on_touch_* / try_judge* / miss 等全部判定逻辑
class_name JudgePoint extends Node2D

## 判定结果转发信号（成绩侧依赖；六字段与 arbiter payload 一致）：
##   note_id / judgment / type / timestamp / residual / press_id
signal note_judged(result: Dictionary)

@export var id: int = 0
@export var speed: float = 500.0
@export var size: Vector2 = Vector2(100, 100)
@export var note_scale: float = 1.0

# ===== 音符管理（arbiter 注册数据源 + 视觉驱动源） =====
var current_notes: Array[Note] = []

# ===== 判定点动画关键帧数据 =====
var position_keyframes: Array[Dictionary] = []  # [{time: float, pos: Vector2}]
var scale_keyframes: Array[Dictionary] = []     # [{time: float, scale: float}]
var rotation_keyframes: Array[Dictionary] = []  # [{time: float, rot: float}]


# ===== 生命周期 =====
func _ready():
	# 等待一帧确保子节点就绪
	await get_tree().process_frame
	
	# 安全地设置碰撞形状
	var collision_shape = get_node_or_null("CollisionShape2D")
	if collision_shape:
		var rect_shape = RectangleShape2D.new()
		rect_shape.extents = size / 2
		collision_shape.shape = rect_shape
	
	# ===== 判定点可视化 =====
	# 主体（蓝色半透明方块）
	var main_sprite = Sprite2D.new()
	var main_texture = PlaceholderTexture2D.new()
	main_texture.size = size
	main_sprite.texture = main_texture
	main_sprite.modulate = Color(0, 0.5, 1, 0.7)  # 蓝色半透明
	main_sprite.position = Vector2.ZERO
	main_sprite.z_index = -1
	add_child(main_sprite)
	
	# 白色边框
	var border = Sprite2D.new()
	var border_texture = PlaceholderTexture2D.new()
	border_texture.size = size + Vector2(10, 10)
	border.texture = border_texture
	border.modulate = Color(1, 1, 1, 0.9)
	border.position = Vector2.ZERO
	border.z_index = -1
	add_child(border)
	
	# 内圈发光效果（可选）
	var inner = Sprite2D.new()
	var inner_texture = PlaceholderTexture2D.new()
	inner_texture.size = size - Vector2(20, 20)
	inner.texture = inner_texture
	inner.modulate = Color(1, 1, 0, 0.5)  # 黄色半透明
	inner.position = Vector2.ZERO
	inner.z_index = -1
	add_child(inner)
	
	print("判定点已创建 - ID: ", id, " 位置: ", position)


# ===== 音符更新（每帧由 game_scene 驱动；里程碑 B 铁律①：update_transform 唯一写者） =====
func update_notes(current_time: float):
	# 清理已释放音符（判定后 judge() 会 queue_free），防幽灵引用
	var i := 0
	while i < current_notes.size():
		if not is_instance_valid(current_notes[i]):
			current_notes.remove_at(i)
		else:
			i += 1
	
	# 先更新判定点自身的动画（移动/旋转/缩放）
	update_animation(current_time)
	
	# 更新所有音符的变换（位置/缩放/旋转）
	for note in current_notes:
		note.update_transform(current_time)


# ===== 触点归属查询（touch_manager.find_judgepoint_at_position 依赖） =====
# 语义：current_notes 中存在未判定的有效音符 → 该判定点参与触点归属。
func has_judgeable_notes() -> bool:
	for note in current_notes:
		if is_instance_valid(note) and not note.is_judged:
			return true
	return false


# ===== 判定结果转发（note.on_judged 的落点 → 成绩侧，单向链无环） =====
func forward_judgment(result: Dictionary) -> void:
	note_judged.emit(result)


# ===== 判定点动画（关键帧系统，谱面解析依赖，勿删） =====
# 添加位置关键帧
func add_position_keyframe(time: float, pos: Vector2):
	position_keyframes.append({"time": time, "pos": pos})
	position_keyframes.sort_custom(func(a, b): return a.time < b.time)


# 添加缩放关键帧
func add_scale_keyframe(time: float, scale_val: float):
	scale_keyframes.append({"time": time, "scale": scale_val})
	scale_keyframes.sort_custom(func(a, b): return a.time < b.time)


# 添加旋转关键帧
func add_rotation_keyframe(time: float, rot: float):
	rotation_keyframes.append({"time": time, "rot": rot})
	rotation_keyframes.sort_custom(func(a, b): return a.time < b.time)


# 更新判定点动画（每帧调用）
func update_animation(current_time: float):
	# 更新位置
	if position_keyframes.size() > 0:
		var new_pos = interpolate_keyframe(current_time, position_keyframes, "pos")
		if new_pos != null:
			position = new_pos
	
	# 更新缩放
	if scale_keyframes.size() > 0:
		var scale_val = interpolate_keyframe(current_time, scale_keyframes, "scale")
		if scale_val != null:
			scale = Vector2(scale_val, scale_val)
	
	# 更新旋转
	if rotation_keyframes.size() > 0:
		var new_rot = interpolate_keyframe(current_time, rotation_keyframes, "rot")
		if new_rot != null:
			rotation_degrees = new_rot


# 关键帧插值（线性插值）
func interpolate_keyframe(current_time: float, keyframes: Array, property: String) -> Variant:
	if keyframes.size() == 0:
		return null
	
	# 时间未到第一个关键帧
	if current_time <= keyframes[0].time:
		return keyframes[0][property]
	
	# 时间超过最后一个关键帧
	if current_time >= keyframes[-1].time:
		return keyframes[-1][property]
	
	# 找到当前所在的关键帧区间
	for i in range(keyframes.size() - 1):
		var k1 = keyframes[i]
		var k2 = keyframes[i + 1]
		if current_time >= k1.time and current_time <= k2.time:
			var t = (current_time - k1.time) / (k2.time - k1.time)
			t = ease(t, 0.5)  # 缓动曲线让动画更平滑
			
			# 根据属性类型返回插值
			if typeof(k1[property]) == TYPE_VECTOR2:
				return k1[property].lerp(k2[property], t)
			else:
				return lerp(k1[property], k2[property], t)
	
	return keyframes[-1][property]
