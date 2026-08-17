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
		
		# ===== 生成这个判定点上的音符（#004：解析剥离至 _parse_note——motion 归一化 + 锚点硬校验）=====
		for note_data in point_data["notes"]:
			var note := _parse_note(note_data)
			if note == null:
				continue  # #004 按音符拒绝加载（混血 type / 未知 type / 锚点校验失败），不整谱拒绝
			
			point.current_notes.append(note)
			point.add_child(note)
			# 【#005 C 落地修复】音符加入 "notes" 组，供 debug_visuals 纯视觉层收集
			# （音符是判定点子节点而非 game_scene 直接子节点，不分组则视觉层收集不到）
			note.add_to_group("notes")
			# 【#003 批三】判定结果流出：arbiter → note.on_judged → judge()（视觉/日志/清理）
			# judge() 的 forward_judgment 依赖 judge_point 非空，此处回填所属判定点（最小修复）
			note.judge_point = point
			note.on_judged.connect(note.judge)
			print("创建音符 - 类型: ", note.note_type, " 命中时间: ", note.hit_time)
		
		# 按命中时间排序
		point.current_notes.sort_custom(func(a, b): return a.hit_time < b.hit_time)
		print("判定点 ", point.id, " 上有 ", point.current_notes.size(), " 个音符")


# ===== #004 解析层：motion 剥离 + type 归一化 + 锚点硬校验 =====
## 混血 type 黑名单（契约红线 1：motion 名不得混入 type 字段）——检测到即拒绝加载该音符
const BANNED_HYBRID_TYPES: Array[String] = [
	"rotated_tap", "rotated_hold", "rotate_tap", "rotate_hold",
	"translate_tap", "translate_hold", "scaled_tap", "scaled_hold",
	"opacity_tap", "opacity_hold",  # #006：opacity motion 名不得混入 type（对称补齐，红线 1）
]

## 解析单个音符数据 → Note（失败返回 null，由调用方跳过；按音符拒绝，不整谱拒绝——Q5 定案）
func _parse_note(note_data: Dictionary) -> Note:
	var type := str(note_data.get("type", "translate"))
	var motion: Dictionary = note_data.get("motion", {}).duplicate(true)
	
	# 红线 1：混血 type 拒绝加载（工单 §4.1 / 契约 §三）
	if type in BANNED_HYBRID_TYPES:
		push_warning("[#004] 混血 type '%s' 拒绝加载（time=%s）——契约红线 1：motion 名不得混入 type" % [type, str(note_data.get("time", "?"))])
		return null
	
	var note := Note.new()
	note.hit_time = float(note_data["time"])
	note.duration = float(note_data.get("duration", 1.0))
	# 【#005 验收反馈】显示时间：缺省 -1 → note 内部回落 duration（既有行为不变）
	note.visible_time = float(note_data.get("visible_time", -1.0))
	
	# ===== type 归一化（基础类型；旧格式兼容迁移）=====
	match type:
		"translate":
			# 旧格式平移：现状保留（飞行演出）
			note.note_type = Note.NoteType.TRANSLATE
			note.start_offset = Vector2(note_data["start_offset"][0], note_data["start_offset"][1])
			note.end_offset = Vector2(note_data["end_offset"][0], note_data["end_offset"][1])
		
		"scale":
			# 旧格式兼容迁移（#005，对齐 #004 rotate 先例）：type="scale" → tap（TRANSLATE）+ motion_scale。
			# 旧语义 start_scale→end_scale（duration 内 lerp，判定时刻 = end_scale）用 constant 等效重建：
			# start = start_scale；end 按红线② 折叠到恒 1.0（判定时刻标准大小保持，契约 v11.2 §11.7）。
			# 锚点硬校验豁免：旧谱面曲线本就不符合单硬锚点（零迁移成本承诺优先，对齐 rotate 旧格式豁免）。
			note.note_type = Note.NoteType.TRANSLATE
			note.start_offset = Vector2.ZERO
			note.end_offset = Vector2.ZERO
			var start_s := float(note_data.get("start_scale", 2.0))
			var end_s := float(note_data.get("end_scale", 1.0))
			note.motion_scale = ScaleMotion.from_dict({"start": start_s})
			if absf(end_s - 1.0) > 1e-3:
				push_warning("[#005] 旧格式 type='scale' 已迁移为 tap + motion.scale（time=%s），旧 end_scale=%.3f 归一化为判定时刻 1.0" % [str(note_data["time"]), end_s])
			else:
				push_warning("[#005] 旧格式 type='scale' 已迁移为 tap + motion.scale（time=%s），建议改用新格式（type='tap' + motion.scale）" % str(note_data["time"]))
		
		"rotate":
			# 旧格式兼容迁移（工单 §4.1：零迁移成本、打印迁移警告、不报错）：
			# type="rotate" → 归一化 tap（TRANSLATE）+ motion_rotation。
			# 旧语义 start_rotation→end_rotation（duration 内 lerp，判定时刻 = end_rotation）
			# 用 keyframes 等效重建：[-duration, start_rotation] → [0, end_rotation]（判定时刻 = 0° 保持）。
			# 锚点硬校验豁免：旧谱面曲线本就不符合三锚点（§4.3 面向新格式制谱），零迁移成本承诺优先。
			note.note_type = Note.NoteType.TRANSLATE
			note.start_offset = Vector2.ZERO
			note.end_offset = Vector2.ZERO
			var start_r := float(note_data.get("start_rotation", 360.0))
			var end_r := float(note_data.get("end_rotation", 0.0))
			var dur := float(note_data.get("duration", 1.0))
			note.motion_rotation = RotationMotion.from_dict({
				"keyframes": [
					{"time": -dur, "deg": start_r},
					{"time": 0.0, "deg": end_r},
				]
			})
			push_warning("[#004] 旧格式 type='rotate' 已迁移为 tap + motion.rotate（time=%s），建议改用新格式（type='tap' + motion.rotate）" % str(note_data["time"]))
		
		"touch", "drag":
			# 【#001 隐藏 P0 修复】此前缺 drag 分支，
			# drag 音符被创建为默认 TRANSLATE，导致判定分支永不触发
			# 【v3.2】drag 更名 touch（colucky 设计确认：触碰音符，非拖拽）；
			# "drag" 保留为兼容别名（旧谱面无需改）
			note.note_type = Note.NoteType.TOUCH
			note.start_offset = Vector2(note_data["start_offset"][0], note_data["start_offset"][1])
			note.end_offset = Vector2(note_data["end_offset"][0], note_data["end_offset"][1])
			note.required_hold_time = float(note_data.get("required_hold_time", 0.3))
		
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
			note.required_hold_time = float(note_data.get("required_hold_time", 0.5))
			# 【#006 R1】hold 视觉终止时刻：谱面显式 hold_end > hit_time 用之，否则回落 hit_time + required_hold_time
			var hold_end_raw := float(note_data.get("hold_end", -1.0))
			note.hold_end_time = hold_end_raw if hold_end_raw > note.hit_time else note.hit_time + note.required_hold_time
		
		"tap":
			# 【#004】新格式基础类型 tap：默认飞行（与旧 translate 行为一致），motion 段再叠加修饰
			note.note_type = Note.NoteType.TRANSLATE
			note.start_offset = Vector2(0, 300)
			note.end_offset = Vector2.ZERO
		
		_:
			# 【#004 加强】未知 type 拒绝加载（旧实现静默变 translate，属隐患）
			push_warning("[#004] 未知 type '%s' 拒绝加载（time=%s）" % [type, str(note_data.get("time", "?"))])
			return null
	
	# ===== motion 修饰层剥离（工单 §4.1/§4.2；新格式走锚点硬校验）=====
	if motion.has("rotate"):
		var rot_data: Dictionary = motion["rotate"]
		# 锚点硬校验（§4.3）：曲线必须精确经过三锚点 A1(-80ms,-15°) / A2(0ms,0°) / A3(+80ms,+15°)；
		# keyframes 容差 1e-3°、constant 容差 0.5ms/0.5°（Q5 定案）；失败 → 按音符拒绝加载
		if not AnchorValidator.validate_rotate(rot_data):
			push_warning("[#004] 音符 time=%s 旋转锚点校验失败，拒绝加载——三锚点：A1(-80ms,-15°) / A2(0ms,0°) / A3(+80ms,+15°)" % str(note_data.get("time", "?")))
			return null
		note.motion_rotation = RotationMotion.from_dict(rot_data)
		# 旋转音符不飞行（colucky 定调，工单 §1.1/§4.1）：无 translate motion 时位置 = 判定点处，仅旋转演出
		if not motion.has("translate"):
			note.start_offset = Vector2.ZERO
			note.end_offset = Vector2.ZERO
	
	# motion.scale（#005 新格式）：单硬锚点校验（Q3 定案：判定时刻 size ≈ 1.0 ± 1e-3，start 自由）；
	# keyframes 0ms 帧必须存在或由插值精确重现 1.0；失败 → 按音符拒绝加载（不整谱拒绝）
	if motion.has("scale"):
		var sc_data: Dictionary = motion["scale"]
		if not AnchorValidator.validate_scale(sc_data):
			push_warning("[#005] 音符 time=%s 缩放锚点校验失败，拒绝加载——单硬锚点：判定时刻 size=1.0 ± 1e-3" % str(note_data.get("time", "?")))
			return null
		note.motion_scale = ScaleMotion.from_dict(sc_data)
		# 缩放音符不飞行（colucky 定调，工单 §1.1）：无 translate motion 时位置 = 判定点处，仅缩放演出
		if not motion.has("translate"):
			note.start_offset = Vector2.ZERO
			note.end_offset = Vector2.ZERO
	
	# motion.opacity（#006 新格式）：无 t_hit 硬锚点（唯一非几何 motion，三收敛 + 一自由）；
	# constant 要求 appear_offset > 0 且 start_alpha ∈ [0,1]；keyframes 要求帧数 ≥ 2 + t=0 被区间覆盖
	# （值域超界 clamp+warn 不拒绝）；失败 → 按音符拒绝加载（不整谱拒绝）
	if motion.has("opacity"):
		var op_data: Dictionary = motion["opacity"]
		if not AnchorValidator.validate_opacity(op_data):
			push_warning("[#006] 音符 time=%s 不透明度校验失败，拒绝加载——constant 需 appear_offset>0 且 start_alpha∈[0,1]；keyframes 需覆盖判定时刻" % str(note_data.get("time", "?")))
			return null
		note.motion_opacity = OpacityMotion.from_dict(op_data)
		# opacity 纯视觉、不改变飞行/几何：不置 start_offset ZERO（与 rotate/scale「不飞行」语义无关）
	
	# motion.translate（#006 motion 化，第三个 motion 升级）：单硬锚点校验（判定时刻
	# |offset| ≤ 1e-3 + t=0 被区间覆盖，与 scale 同构）；constant 构造性恒通过（end≡ZERO 隐含，红线②）；
	# 失败 → 按音符拒绝加载（不整谱拒绝）。旧实现（直接覆盖 start_offset/end_offset 字段）已替换。
	if motion.has("translate"):
		var tr_data: Dictionary = motion["translate"]
		if not AnchorValidator.validate_translate(tr_data):
			push_warning("[#006] 音符 time=%s 平移锚点校验失败，拒绝加载——单硬锚点：判定时刻 offset≈[0,0] ± 1e-3" % str(note_data.get("time", "?")))
			return null
		note.motion_translate = TranslateMotion.from_dict(tr_data)
	
	return note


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
