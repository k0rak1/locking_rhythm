# game_scene.gd
extends Node2D

@onready var music_player: AudioStreamPlayer = $MusicPlayer
@onready var judge_points: Array[JudgePoint] = []

var is_playing: bool = false
var last_print_time: float = 0.0  # 用于调试打印
## 【v3.3.1】仲裁器实例：class_name 与 autoload 同名撞车，必须经节点路径取实例，
## 不能直接用全局标识符 JudgmentArbiter（会被解析为类型）。
var arbiter: JudgmentArbiter = null


func _ready():
	load_chart("res://charts/test_chart.json")
	# 【#003 批三】双向绑定仲裁器 + 注册判定点（load_chart 之后，音符已就绪）
	# 【v3.3.1】修复撞车：get_node 取 autoload 实例（/root/ 路径无歧义）
	# 【v3.3.2】autoload 改名 Arbiter（避免与 class_name JudgmentArbiter 同名遮蔽）
	# 【v3.3.5】双名探测：优先 /root/Arbiter，兼容编辑器缓存旧配置的 /root/JudgmentArbiter
	arbiter = _resolve_arbiter()
	arbiter.set_touch_source(TouchManager)
	TouchManager.bind_arbiter(arbiter)
	for point in judge_points:
		arbiter.register_judge_point(point)
		# 【#003 批三·观察侧】成绩日志（生产主链是 note.on_judged，此为旁路打印，不参与判定）
		point.note_judged.connect(func(result): print("判定: ", result.get("type"), " → ", result.get("judgment"), " (note_id=", result.get("note_id"), ")"))
	print("仲裁器注册完成：", arbiter.registry_size(), " 个音符条目")
	start_game()


# 【v3.3.5】双名探测：优先 /root/Arbiter（新配置），回退 /root/JudgmentArbiter（编辑器缓存旧配置）
func _resolve_arbiter() -> JudgmentArbiter:
	var a := get_node_or_null("/root/Arbiter") as JudgmentArbiter
	if a == null:
		a = get_node_or_null("/root/JudgmentArbiter") as JudgmentArbiter
		if a != null:
			push_warning("autoload 仍是旧名 JudgmentArbiter（project.godot 可能未重载），已自动兼容；建议完全重启编辑器")
	if a == null:
		push_error("找不到仲裁器 autoload（/root/Arbiter 或 /root/JudgmentArbiter 均不存在）——请检查 project.godot 的 [autoload] 段")
	return a


func load_chart(chart_path: String):
	# 读取并解析 JSON 文件
	var file = FileAccess.open(chart_path, FileAccess.READ)
	if not file:
		print("错误：无法加载谱面文件 ", chart_path)
		return
	
	var json_text = file.get_as_text()
	var chart_data = JSON.parse_string(json_text)
	file.close()
	
	if chart_data == null:
		print("错误：JSON 解析失败")
		return
	
	print("成功加载谱面：", chart_data["song_name"])
	
	# 根据谱面数据生成判定点和音符
	for point_data in chart_data["judge_points"]:
		var point = JudgePoint.new()
		point.id = point_data["id"]
		point.speed = point_data.get("speed", 500.0)  # 默认流速500
		
		# 设置初始位置
		var initial_pos = point_data.get("initial_pos", [0, 0])
		point.position = Vector2(initial_pos[0], initial_pos[1])
		
		# ===== 加载判定点关键帧动画（可选）=====
		# 位置关键帧
		if point_data.has("position_keyframes"):
			for kf in point_data["position_keyframes"]:
				var pos = Vector2(kf["pos"][0], kf["pos"][1])
				point.add_position_keyframe(kf["time"], pos)
		
		# 缩放关键帧
		if point_data.has("scale_keyframes"):
			for kf in point_data["scale_keyframes"]:
				point.add_scale_keyframe(kf["time"], kf["scale"])
		
		# 旋转关键帧
		if point_data.has("rotation_keyframes"):
			for kf in point_data["rotation_keyframes"]:
				point.add_rotation_keyframe(kf["time"], kf["rot"])
		
		add_child(point)
		judge_points.append(point)
		
		# 将这个判定点加入组，以便 TouchManager 查找
		point.add_to_group("judge_points")
		
		# ===== 生成这个判定点上的音符 =====
		for note_data in point_data["notes"]:
			var note = Note.new()
			
			# 基础属性
			note.hit_time = note_data["time"]
			note.duration = note_data.get("duration", 1.0)
			
			# 获取音符类型（默认平移）
			var note_type_str = note_data.get("type", "translate")
			match note_type_str:
				"translate":
					note.note_type = Note.NoteType.TRANSLATE
					note.start_offset = Vector2(note_data["start_offset"][0], note_data["start_offset"][1])
					note.end_offset = Vector2(note_data["end_offset"][0], note_data["end_offset"][1])
				
				"scale":
					note.note_type = Note.NoteType.SCALE
					note.start_scale = note_data.get("start_scale", 2.0)
					note.end_scale = note_data.get("end_scale", 1.0)
				
				"rotate":
					note.note_type = Note.NoteType.ROTATE
					note.start_rotation_deg = note_data.get("start_rotation", 360.0)
					note.end_rotation_deg = note_data.get("end_rotation", 0.0)
				
				"touch", "drag":
					# 【#001 隐藏 P0 修复】此前缺 drag 分支，
					# drag 音符被创建为默认 TRANSLATE，导致判定分支永不触发
					# 【v3.2】drag 更名 touch（colucky 设计确认：触碰音符，非拖拽）；
					# "drag" 保留为兼容别名（旧谱面无需改）
					note.note_type = Note.NoteType.TOUCH
					note.start_offset = Vector2(note_data["start_offset"][0], note_data["start_offset"][1])
					note.end_offset = Vector2(note_data["end_offset"][0], note_data["end_offset"][1])
					note.required_hold_time = note_data.get("required_hold_time", 0.3)
				
				"flick":
					# 【v3.2】flick（滑动音符）预留：契约占位，前期不实现。
					# 设计开放问题（滑动方向/起点/判定窗口）留待后续专门工单。
					note.note_type = Note.NoteType.FLICK
					note.start_offset = Vector2(note_data.get("start_offset", [0, 300])[0], note_data.get("start_offset", [0, 300])[1])
					note.end_offset = Vector2(note_data.get("end_offset", [0, 0])[0], note_data.get("end_offset", [0, 0])[1])
				
				"hold":
					# 【#001 隐藏 P0 修复】同上，hold 分支缺失，
					# hold 豁免验证的前提是存在真实 HOLD 音符
					note.note_type = Note.NoteType.HOLD
					note.start_offset = Vector2(note_data["start_offset"][0], note_data["start_offset"][1])
					note.end_offset = Vector2(note_data["end_offset"][0], note_data["end_offset"][1])
					note.required_hold_time = note_data.get("required_hold_time", 0.5)
			
			point.current_notes.append(note)
			point.add_child(note)
			# 【#005 C 落地修复】音符加入 "notes" 组，供 debug_visuals 纯视觉层收集
			# （音符是判定点子节点而非 game_scene 直接子节点，不分组则视觉层收集不到）
			note.add_to_group("notes")
			# 【#003 批三】判定结果流出：arbiter → note.on_judged → judge()（视觉/日志/清理）
			# judge() 的 forward_judgment 依赖 judge_point 非空，此处回填所属判定点（最小修复）
			note.judge_point = point
			note.on_judged.connect(note.judge)
			print("创建音符 - 类型: ", note_type_str, " 命中时间: ", note.hit_time)
		
		# 按命中时间排序
		point.current_notes.sort_custom(func(a, b): return a.hit_time < b.hit_time)
		print("判定点 ", point.id, " 上有 ", point.current_notes.size(), " 个音符")


func start_game():
	music_player.play()
	ChartClock.start()  # 【#001】统一时间源：不再自行记录 chart_start_time
	is_playing = true
	print("游戏开始！音乐播放中...")


func _process(_delta):
	if not is_playing:
		return
	
	var current_time = ChartClock.now()  # 【#001】统一时间源：谱面相对时间
	
	# 更新所有判定点（含幽灵引用清理：judge() 会 queue_free，帧末释放后在此移除）
	for point in judge_points:
		point.update_notes(current_time)
	
	# === 调试信息（每秒打印一次）===
	# 【v3.3.9 修复】打印段必须在 update_notes 之后：判定（arbiter.tick 在上帧末尾）
	# → judge() queue_free → 帧末真正释放 → 若打印段在前，本帧会读到已释放音符
	# （Invalid access ... previously freed）。双保险：is_instance_valid 防御。
	if int(current_time) > int(last_print_time):
		last_print_time = current_time
		print("=== 游戏时间: ", "%.2f" % current_time, "秒 ===")
		for point in judge_points:
			if point.current_notes.size() > 0:
				var next_note = point.current_notes[0]
				if not is_instance_valid(next_note):
					continue  # 幽灵引用防御（update_notes 已清理，正常不会走到）
				# 【#001 连带修复】原 3 元素数组索引在 DRAG/HOLD 分支补全后会越界，
				# 改用字典安全映射
				var note_type_str = {
					Note.NoteType.TRANSLATE: "tap",
					Note.NoteType.ROTATE: "rotate",
					Note.NoteType.SCALE: "scale",
					Note.NoteType.TOUCH: "touch",
					Note.NoteType.HOLD: "hold",
					Note.NoteType.FLICK: "flick",
				}.get(next_note.note_type, "未知")
				print("  判定点 ", point.id, " 下一个音符: ", note_type_str, " 命中时间: ", next_note.hit_time)
	
	# 【#003 批三】仲裁器四步判定主循环（时间源 ChartClock，不自累加）
	if arbiter != null:
		arbiter.tick(current_time)


# ===== 辅助函数：圆形等时线定位 =====
# 根据距离计算音符位置（用于制谱器，P1阶段可选）
# 参数：
#   speed: 流速（像素/秒）
#   time_diff: 时间差（秒）
#   input_x: 已知的X坐标（可选）
#   input_y: 已知的Y坐标（可选）
func calculate_note_position_from_distance(speed: float, time_diff: float, input_x = null, input_y = null) -> Vector2:
	var distance = speed * time_diff
	var note_pos = Vector2.ZERO
	
	if input_x != null:
		# 已知x，计算y（确保距离足够大）
		var abs_x = abs(input_x)
		if distance >= abs_x:
			var abs_y = sqrt(distance * distance - abs_x * abs_x)
			note_pos = Vector2(input_x, abs_y)
		else:
			print("警告：距离不足以到达X坐标 ", input_x)
			return Vector2(input_x, 0)
	elif input_y != null:
		var abs_y = abs(input_y)
		if distance >= abs_y:
			var abs_x = sqrt(distance * distance - abs_y * abs_y)
			note_pos = Vector2(abs_x, input_y)
		else:
			print("警告：距离不足以到达Y坐标 ", input_y)
			return Vector2(0, input_y)
	
	return note_pos
