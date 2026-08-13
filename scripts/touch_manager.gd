# ============================================
# touch_manager.gd (AutoLoad 单例)
# 功能：管理多指触摸，实现多判定点同时判定
# 继承：Node（纯逻辑节点，不需要显示）
# ============================================

extends Node

# 信号：当所有手指触摸处理完成时发射
# 参数 press_map: {判定点: 判定结果字符串}
signal all_touches_processed(press_map: Dictionary)

# ===== 变量定义 =====

# 当前所有正在触摸的手指
# {触摸ID: 触摸位置(Vector2)}
var active_touches: Dictionary = {}

# 当前新按下的手指（仅在本帧内按下的）
# {触摸ID: 触摸位置(Vector2)}
var frame_touches: Dictionary = {}

# 当前新抬起的手指（仅在本帧内抬起的）
# {触摸ID: 触摸位置(Vector2)}
var frame_releases: Dictionary = {}

# 触摸ID 与 判定点的绑定关系
# {触摸ID: 对应的判定点对象}
var touch_to_judgepoint: Dictionary = {}

# ===== 输入处理 =====

# Godot内置函数：当发生输入事件时自动调用
func _input(event: InputEvent):
	# 只处理屏幕触摸事件
	if event is InputEventScreenTouch:
		if event.pressed:
			# 手指按下
			active_touches[event.index] = event.position      # 记录到活跃触摸
			frame_touches[event.index] = event.position      # 记录到帧触摸（用于本帧判定）
		else:
			# 手指抬起
			active_touches.erase(event.index)                # 从活跃触摸中移除
			frame_releases[event.index] = event.position     # 记录到帧抬起（用于本帧处理）

# ===== 帧循环 =====

# Godot内置函数：每帧调用
func _process(delta):
	# 处理本帧抬起的触摸（用于 Hold 中途松开检测）
	if frame_releases.size() > 0:
		process_touch_ends()
	
	# 如果本帧有新按下的手指，处理多指判定
	if frame_touches.size() > 0:
		process_multitouch()
	
	# 处理完后清空帧触摸记录，下一帧重新开始收集
	frame_touches.clear()
	frame_releases.clear()

# ===== 触摸结束处理 =====

# 处理触摸抬起，通知对应的判定点
func process_touch_ends():
	for touch_id in frame_releases.keys():
		var point = touch_to_judgepoint.get(touch_id)
		if point:
			# 通知判定点有手指抬起（用于 Hold 中途松开）
			point.on_touch_end(touch_id)
		touch_to_judgepoint.erase(touch_id)

# ===== 核心判定逻辑 =====

# 处理多指同时触摸判定的核心函数
func process_multitouch():
	# ----- 第一步：找出所有被按下的判定点，并通知触摸开始 -----
	# pressed_points 结构：{判定点对象: [触摸ID1, 触摸ID2, ...]}
	var pressed_points: Dictionary = {}
	
	# 遍历本帧所有新按下的手指
	for touch_id in frame_touches.keys():
		var touch_pos = frame_touches[touch_id]           # 获取触摸位置
		var hit_point = find_judgepoint_at_position(touch_pos)  # 找到这个位置对应的判定点
		
		if hit_point:
			# 记录：这个判定点被这个手指按下了
			if not pressed_points.has(hit_point):
				pressed_points[hit_point] = []
			pressed_points[hit_point].append(touch_id)
			
			# 记录手指与判定点的绑定关系
			touch_to_judgepoint[touch_id] = hit_point
			
			# 【新增】通知判定点有触摸开始（用于 Drag/Hold）
			hit_point.on_touch_start(touch_id, touch_pos)
	
	# ----- 第二步：对每个被按下的判定点执行 Tap 判定 -----
	var judge_results = {}
	var current_time = Time.get_ticks_usec() / 1000000.0  # 获取当前精确时间（秒）
	
	for point in pressed_points.keys():
		# 调用判定点的判定方法，传入当前时间
		# try_judge 返回值：判定结果字符串（"perfect"/"good"/"miss"/"no_note"/"no_press"/"special"）
		var success = point.try_judge(current_time)
		judge_results[point] = success
	
	# ----- 第三步：发送信号，通知其他模块判定结果（用于UI、特效等）-----
	all_touches_processed.emit(judge_results)

# ===== 辅助函数 =====

# 根据屏幕触摸位置，找到应该判定的判定点
# 参数 screen_pos: 触摸位置的屏幕坐标
# 返回值: 找到的判定点对象，如果没有则返回 null
func find_judgepoint_at_position(screen_pos: Vector2) -> JudgePoint:
	# 收集所有有待判定音符的判定点
	var judgeable_points: Array[JudgePoint] = []
	
	# 从场景树中获取所有属于 "judge_points" 组的节点
	for point in get_tree().get_nodes_in_group("judge_points"):
		# 检查这个判定点是否有等待判定的音符，且该音符尚未被判定
		if point.pending_note and not point.pending_note.is_judged:
			judgeable_points.append(point)
	
	# 按距离优先级排序：触摸位置越近的判定点，优先级越高
	# 这样当多个判定点重叠时，会选择最近的那个
	judgeable_points.sort_custom(func(a, b): 
		return a.global_position.distance_to(screen_pos) < b.global_position.distance_to(screen_pos)
	)
	
	# 返回最近的判定点，如果没有则返回 null
	return judgeable_points[0] if judgeable_points.size() > 0 else null
