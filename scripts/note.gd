# note.gd
class_name Note extends Node2D

enum NoteType { TRANSLATE, ROTATE, SCALE, DRAG, HOLD }

@export var note_type: NoteType = NoteType.TRANSLATE
@export var hit_time: float = 0.0

# ===== 平移专用 =====
@export var start_offset: Vector2 = Vector2(0, 300)   # 相对于判定点的起始偏移
@export var end_offset: Vector2 = Vector2.ZERO        # 相对于判定点的终点偏移（判定时）

# ===== 缩放专用 =====
@export var start_scale: float = 2.0                  # 起始缩放倍数
@export var end_scale: float = 1.0                    # 目标缩放倍数（判定时）

# ===== 旋转专用 =====
@export var start_rotation_deg: float = 360.0         # 起始角度
@export var end_rotation_deg: float = 0.0             # 目标角度（判定时）

# ===== Drag/Hold 专用 =====
@export var required_hold_time: float = 0.5           # Hold 需要按住的时间（秒）
@export var fill_color: Color = Color.YELLOW          # 填充颜色（视觉用）

@export var duration: float = 1.0                     # 从起点到终点的时间

var is_judged: bool = false

# ===== 触摸状态（Drag/Hold 专用）=====
var is_touched: bool = false
var touch_start_time: float = 0.0
var current_fill: float = 0.0  # 0-1 填充进度


# ===== 生命周期 =====
func _ready():
	# ===== 临时可视化（测试用，正式版可删除）=====
	# 创建一个可见的圆形/方形作为音符显示
	var sprite = Sprite2D.new()
	var temp_texture = PlaceholderTexture2D.new()
	temp_texture.size = Vector2(30, 30)
	sprite.texture = temp_texture
	sprite.modulate = Color(1, 0.5, 0, 0.9)  # 橙色，半透明
	sprite.z_index = 10
	add_child(sprite)
	
	# 可选：添加一个发光效果的外圈，方便观察位置
	var outline = Sprite2D.new()
	var outline_texture = PlaceholderTexture2D.new()
	outline_texture.size = Vector2(36, 36)
	outline.texture = outline_texture
	outline.modulate = Color(1, 1, 0, 0.5)  # 黄色半透明
	outline.position = Vector2(0, 0)
	outline.z_index = 10
	add_child(outline)
	
	# 如果是 Drag 或 Hold 音符，添加虚线效果提示（测试用）
	if note_type == NoteType.DRAG:
		sprite.modulate = Color(0.5, 0.8, 1, 0.8)  # 淡蓝色表示触碰类
		outline.modulate = Color(1, 1, 1, 0.6)
	elif note_type == NoteType.HOLD:
		sprite.modulate = Color(0.8, 0.5, 1, 0.8)  # 淡紫色表示长按类
		outline.modulate = Color(1, 1, 0, 0.7)


# ===== 核心变换逻辑 =====
# 获取当前动画进度（0-1）
func get_progress(current_time: float) -> float:
	var time_to_hit = hit_time - current_time
	var progress = 1.0 - clamp(time_to_hit / duration, 0.0, 1.0)
	return ease(progress, 0.5)  # 缓动曲线


# 更新位置/缩放/旋转（每帧由判定点调用）
func update_transform(current_time: float, judge_point: JudgePoint):
	var progress = get_progress(current_time)
	
	match note_type:
		NoteType.TRANSLATE:
			# 平移音符：从起始偏移移动到判定点
			var current_offset = start_offset.lerp(end_offset, progress)
			position = judge_point.position + current_offset
			# 平移音符不跟随判定点的变换
			scale = judge_point.scale
			rotation = judge_point.rotation
			
		NoteType.SCALE:
			# 缩放音符：固定在判定点位置
			position = judge_point.position
			var current_scale_value = lerp(start_scale, end_scale, progress)
			scale = Vector2(current_scale_value, current_scale_value)
			rotation = 0.0
			# 调试打印（测试用）
			if progress > 0.99:
				print("缩放音符 - 进度: ", progress, " 缩放: ", scale)
			
		NoteType.ROTATE:
			# 旋转音符：固定在判定点位置
			position = judge_point.position
			scale = Vector2.ONE
			var current_angle = lerp(start_rotation_deg, end_rotation_deg, progress)
			rotation_degrees = current_angle
			# 应用透明度提示
			var alpha = get_rotate_alpha()
			modulate.a = alpha
		
		NoteType.DRAG, NoteType.HOLD:
			# Drag 和 Hold 使用平移方式移动
			var current_offset = start_offset.lerp(end_offset, progress)
			position = judge_point.position + current_offset
			scale = Vector2.ONE
			rotation = 0.0


# ===== 旋转辅助函数（用于透明度提示）=====
# 获取当前角度与目标角度(0°)的差值
func get_angle_diff() -> float:
	if note_type != NoteType.ROTATE:
		return 0.0
	var current_angle = rotation_degrees
	var target_angle = 0.0
	var diff = abs(current_angle - target_angle)
	# 处理360°环绕（例如350°实际只差10°）
	return min(diff, 360 - diff)


# 获取旋转提示透明度（0-1），越接近0°越不透明
func get_rotate_alpha() -> float:
	var angle_diff = get_angle_diff()
	var max_angle = 90.0  # 90°外完全透明
	if angle_diff >= max_angle:
		return 0.0
	# 越接近0°越不透明
	return 1.0 - (angle_diff / max_angle)


# ===== Hold 音符专用方法 =====
# 更新长按填充进度，返回是否完成
func update_hold_progress(current_time: float) -> bool:
	if not is_touched:
		return false
	var elapsed = current_time - touch_start_time
	current_fill = clamp(elapsed / required_hold_time, 0.0, 1.0)
	
	# 更新可视化填充效果（临时简化：改变颜色）
	var sprite = get_child(0) if get_child_count() > 0 else null
	if sprite:
		sprite.modulate = fill_color.lerp(Color.GREEN, current_fill)
	
	return current_fill >= 1.0


# ===== 触摸状态重置 =====
func reset_touch_state():
	is_touched = false
	touch_start_time = 0.0
	current_fill = 0.0


# ===== 判定逻辑 =====
func judge(result: String):
	if is_judged:
		return  # 防止重复判定
	
	is_judged = true
	print("音符判定结果：", result)
	
	# 根据判定结果改变颜色（可选）
	var sprite = get_child(0) if get_child_count() > 0 else null
	if sprite:
		match result:
			"perfect":
				sprite.modulate = Color(0, 1, 0, 1)  # 绿色
			"good":
				sprite.modulate = Color(0, 1, 1, 1)  # 青色
			"miss":
				sprite.modulate = Color(1, 0, 0, 1)  # 红色
	
	# 延迟删除，让颜色变化可见（可选）
	await get_tree().create_timer(0.1).timeout
	queue_free()


# ===== 调试功能 =====
# 添加一个调试用的文字，显示命中时间
func _draw():
	if Engine.is_editor_hint():
		return
	var label = Label.new()
	label.text = str(hit_time)
	label.scale = Vector2(0.3, 0.3)
	label.position = Vector2(-15, -20)
	add_child(label)
