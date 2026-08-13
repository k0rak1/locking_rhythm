# judge_point.gd
class_name JudgePoint extends Node2D

signal note_judged(judge_point, note, result)

@export var id: int = 0
@export var speed: float = 500.0
@export var size: Vector2 = Vector2(100, 100)
@export var note_scale: float = 1.0

# ===== 音符管理 =====
var current_notes: Array[Note] = []
var pending_note: Note = null
var is_being_pressed: bool = false
var press_count: int = 0

# ===== Drag/Hold 专用 =====
var active_drag_note: Note = null   # 当前被触摸的 Drag 音符
var active_hold_note: Note = null   # 当前被按住的 Hold 音符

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


# ===== 音符更新 =====
func update_notes(current_time: float):
	# 先更新判定点自身的动画（移动/旋转/缩放）
	update_animation(current_time)
	
	# 更新所有音符的变换（位置/缩放/旋转）
	for note in current_notes:
		note.update_transform(current_time, self)
	
	# 更新 Hold 音符的填充进度
	if active_hold_note and active_hold_note.is_touched:
		if active_hold_note.update_hold_progress(current_time):
			# 填充完成，判定成功
			active_hold_note.judge("perfect")
			note_judged.emit(self, active_hold_note, "perfect")
			current_notes.erase(active_hold_note)
			active_hold_note = null
	
	# 更新待判定音符（仅适用于 Tap 类）
	if current_notes.size() > 0:
		pending_note = current_notes[0]
		# 超出判定窗口200ms后自动miss
		if pending_note.hit_time <= current_time - 0.200:
			miss_note(pending_note)
			current_notes.pop_front()
			pending_note = current_notes[0] if current_notes.size() > 0 else null


func miss_note(note: Note):
	if not note.is_judged:
		note.judge("miss")
		note_judged.emit(self, note, "miss")
		# 注意：不立即删除，让音符继续移动以便观察
		# note.queue_free()


# ===== 触摸处理（由 TouchManager 调用）=====
func on_touch_start(touch_id: int, touch_pos: Vector2):
	press_count += 1
	
	# 检查是否有 Drag/Hold 音符需要响应
	if pending_note and not pending_note.is_judged:
		match pending_note.note_type:
			Note.NoteType.DRAG:
				active_drag_note = pending_note
				pending_note.is_touched = true
				pending_note.touch_start_time = Time.get_ticks_msec() / 1000.0
				# Drag 音符立即判定成功（触碰即成功）
				pending_note.judge("perfect")
				note_judged.emit(self, pending_note, "perfect")
				current_notes.erase(pending_note)
				active_drag_note = null
				
			Note.NoteType.HOLD:
				active_hold_note = pending_note
				pending_note.is_touched = true
				pending_note.touch_start_time = Time.get_ticks_msec() / 1000.0
				# 注意：Hold 不立即判定，等待 update_notes 更新进度
				
			_:
				# Tap 类音符，只记录按下次数的增加
				pass


func on_touch_end(touch_id: int):
	press_count = max(0, press_count - 1)
	
	# 清理 Drag 状态（Drag 已经在触摸开始时判定并移除了）
	if active_drag_note:
		active_drag_note.is_touched = false
		active_drag_note = null
	
	# Hold 中途松开 → Miss
	if active_hold_note:
		if active_hold_note.current_fill < 1.0 and not active_hold_note.is_judged:
			miss_note(active_hold_note)
			current_notes.erase(active_hold_note)
		active_hold_note.is_touched = false
		active_hold_note = null


# 兼容旧的 on_press/on_release（保留用于 Tap 类）
func on_press(_touch_id: int):
	press_count += 1
	if pending_note and not pending_note.is_judged:
		pass  # 不立即判定，等待统一判定


func on_release(_touch_id: int):
	press_count = max(0, press_count - 1)


# ===== 判定逻辑 =====
func try_judge(current_time: float) -> String:
	if not pending_note or pending_note.is_judged:
		return "no_note"
	
	if press_count <= 0:
		return "no_press"
	
	# Drag/Hold 不走时间判定（已在触摸处理中完成）
	if pending_note.note_type == Note.NoteType.DRAG or pending_note.note_type == Note.NoteType.HOLD:
		return "special"
	
	# 根据音符类型选择判定方式
	var result = "miss"
	match pending_note.note_type:
		Note.NoteType.ROTATE:
			result = try_judge_rotate(current_time, pending_note)
		_:
			var time_diff = abs(current_time - pending_note.hit_time)
			result = get_judge_result(time_diff)
	
	if result != "miss":
		pending_note.judge(result)
		note_judged.emit(self, pending_note, result)
		current_notes.pop_front()
		return result
	return "miss"


# 旋转音符的特殊判定
func try_judge_rotate(current_time: float, note: Note) -> String:
	if note.note_type != Note.NoteType.ROTATE:
		return "wrong_type"
	
	# 检查角度是否接近0°
	var angle_diff = note.get_angle_diff()
	if angle_diff > 15.0:  # 超过15°不允许判定
		return "bad_angle"
	
	# 时间判定
	var time_diff = abs(current_time - note.hit_time)
	return get_judge_result(time_diff)


func get_judge_result(time_diff: float) -> String:
	# 判定窗口（秒）
	if time_diff <= 0.080:
		return "perfect"
	elif time_diff <= 0.160:
		return "good"
	else:
		return "miss"


# ===== 判定点动画（关键帧系统）=====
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
