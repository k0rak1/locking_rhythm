# note.gd
# #003 第二批改造：判定已上收 JudgmentArbiter，本类保留数据/视觉/变换，
# 新增判定结果流出信号 on_judged（arbiter → note.on_judged → judge_point → 成绩侧）。
class_name Note extends Node2D

# 【v3.2】drag→touch 更名（colucky 设计确认：触碰音符，非拖拽）。
# FLICK=滑动音符（预留命名，前期不实现；契约占位防解析崩溃）。
# TRANSLATE/ROTATE/SCALE 为遗留的运动行为枚举（#004 将剥离为 motion 修饰层）。
# ⚠️ 枚举顺序禁改（AC-13/J 需求：枚举增删不得改动既有落盘 ID）：
#    仲裁器 CANONICAL_TYPES 按此顺序反查（TRANSLATE,ROTATE,SCALE,TOUCH,HOLD,FLICK）。
enum NoteType { TRANSLATE, ROTATE, SCALE, TOUCH, HOLD, FLICK }

# ===== 判定结果流出（#003 第二批）=====
# 单向链：arbiter → note.on_judged → judge_point.forward_judgment → 成绩侧（无环）。
# 结果六字段（冻结，成绩侧依赖）：
#   note_id: int / judgment: String(perfect|good|miss|success) /
#   type: String(规范名) / timestamp: float / residual: float / press_id: int
# 【v3.3.4】跨类经 emit_signal("on_judged") 流出（arbiter 侧），类内无显式使用 → 忽略误报
@warning_ignore("unused_signal")
signal on_judged(result: Dictionary)

@export var note_type: NoteType = NoteType.TRANSLATE
@export var hit_time: float = 0.0

# ===== 平移专用 =====
@export var start_offset: Vector2 = Vector2(0, 300)   # 相对于判定点的起始偏移
@export var end_offset: Vector2 = Vector2.ZERO        # 相对于判定点的终点偏移（判定时）

# ===== 缩放专用 =====
@export var start_scale: float = 2.0                  # 起始缩放倍数
@export var end_scale: float = 1.0                    # 目标缩放倍数（判定时）

# ===== 旋转专用 =====
@export var start_rotation_deg: float = 360.0         # 起始角度（#004 后仅旧 ROTATE 分支兜底用）
@export var end_rotation_deg: float = 0.0             # 目标角度（判定时）（同上）

# ===== #004 motion 运动修饰层：旋转演出 =====
## rotate 运动修饰层（null = 无旋转演出）。数据由解析层（game_scene._parse_note）注入，
## 渲染归 update_transform（铁律①：update_transform 是变换唯一写者）。
## 判定点（父级）rotation_keyframes 由场景树 Transform2D 链自动叠加，本类禁读父级（Q6 零耦合）。
var motion_rotation: RotationMotion = null

# ===== #005 motion 运动修饰层：缩放演出 =====
## scale 运动修饰层（null = 无缩放演出）。数据由解析层注入，渲染归 update_transform（铁律①）。
## 大小是 scale 自身的视觉时钟（Q7 定案：由大变小「校准」感，判定时刻归位标准大小 1.0），
## 无需额外亮度公式；判定时刻恒采样为 1.0（单硬锚点 A2）。
var motion_scale: ScaleMotion = null

# ===== #006 motion 运动修饰层：透明度演出 + translate motion 化 =====
## opacity 运动修饰层（null = 无渐显演出，alpha 合成因子 ≡ 1.0 → 27 音符零视觉回归）。
## 数据由解析层注入，渲染归 update_transform（铁律①：update_transform 是 transform/modulate 唯一写者）。
## Q4=B 判定前独立渐显：constant 以 appear_offset 为独立时间轴（与 visible_time 解耦）。
var motion_opacity: OpacityMotion = null
## translate 运动修饰层（null = 走既有 start_offset→end_offset 分支，零回归）。数据由解析层注入。
## 单硬锚点（判定时刻归位判定点本地原点）；constant end≡ZERO 隐含（红线②）。
var motion_translate: TranslateMotion = null

# ===== #006 R1 视觉寿命 =====
## hold 视觉终止时刻（秒，谱面相对时间）：hold 判定后保持可见至此再消失（Q5-A 定案）。
## 解析层设置：谱面显式 hold_end > hit_time 用之，否则回落 hit_time + required_hold_time。
## tap/touch 判定即消失（judge() queue_free），不经过本字段。
var hold_end_time: float = -1.0

# ===== Touch/Hold 专用 =====
@export var required_hold_time: float = 0.5           # Hold 需要按住的时间（秒）
@export var fill_color: Color = Color.YELLOW          # 填充颜色（视觉用）

@export var duration: float = 1.0                     # 从起点到终点的时间（接近时长）

# 【#005 验收反馈】显示时间（秒）：音符从「可见」到「判定」的时长。
# -1 = 未指定 → 回落 duration（保持既有行为，零回归）；
# 谱面可显式指定（"visible_time": 0.8）；将来「不透明度/渐显」演出（备案项）
# 以 get_visible_time() 为时间轴归一化。
@export var visible_time: float = -1.0

var is_judged: bool = false

# ===== 触摸状态（Touch/Hold 专用）=====
# 【#001】时间基准说明：touch_start_time / current_fill 均以
# ChartClock.now() 的统一谱面相对时间为基准（秒），
# 与 hit_time / judge_point.update_notes 的时间系完全一致
var is_touched: bool = false
var touch_start_time: float = 0.0
var current_fill: float = 0.0  # 0-1 填充进度

# ===== #003 第二批新增字段 =====
## 全局唯一音符 ID（仲裁器注册时分配；成绩侧/调试用）
var note_id: int = -1
## AC-9 special 运行时状态标记（非谱面字段，触摸处理链/仲裁器置位）
var special_state: bool = false
## 单向引用：所属判定点（judge_point 不得反向持有 note —— miyelai 红线）
var judge_point: JudgePoint = null


# ===== 生命周期 =====
func _ready():
	# ===== 临时可视化（测试用，正式版可删除）=====
	# 创建一个可见的圆形/方形作为音符显示
	var sprite = Sprite2D.new()
	var temp_texture = PlaceholderTexture2D.new()
	temp_texture.size = Vector2(40, 40)
	sprite.texture = temp_texture
	sprite.modulate = Color(1, 0.5, 0, 0.9)  # 橙色，半透明
	sprite.z_index = 10
	add_child(sprite)
	
	# 可选：添加一个发光效果的外圈，方便观察位置
	var outline = Sprite2D.new()
	var outline_texture = PlaceholderTexture2D.new()
	outline_texture.size = Vector2(48, 48)
	outline.texture = outline_texture
	outline.modulate = Color(1, 1, 0, 0.5)  # 黄色半透明
	outline.position = Vector2(0, 0)
	outline.z_index = 10
	add_child(outline)
	
	# 类型区分视觉（测试用）：tap=橙方 / touch=青色菱形 / hold=品红长条
	# 【v3.2】形状+颜色双通道区分（colucky 反馈"全是品红"——暖色屏/色觉差异下仅靠色相不可靠，
	# 方块/菱形/长条三种形状即使全色盲也能分辨）
	if note_type == NoteType.TOUCH:
		sprite.rotation_degrees = 45.0            # 方块旋转45°=菱形（touch 专属形状）
		sprite.modulate = Color(0.2, 0.9, 1.0, 1.0)  # 亮青色（与橙 tap / 品红 hold 明显区分）
		outline.modulate = Color(1, 1, 1, 0.6)
	elif note_type == NoteType.HOLD:
		# 长条造型 + 品红基色：与 tap 明显区分；按住后品红→绿渐变显示填充进度
		temp_texture.size = Vector2(36, 72)
		sprite.texture = temp_texture
		sprite.modulate = Color(1.0, 0.25, 0.85, 0.9)  # 品红色表示长按类
		outline_texture.size = Vector2(44, 80)
		outline.texture = outline_texture
		outline.modulate = Color(1, 1, 1, 0.55)
		fill_color = Color(1.0, 0.25, 0.85)  # 进度起点=品红（按住后向绿色渐变，进度可见）


# ===== 核心变换逻辑 =====
# 获取当前动画进度（0-1）
func get_progress(current_time: float) -> float:
	var time_to_hit = hit_time - current_time
	var progress = 1.0 - clamp(time_to_hit / duration, 0.0, 1.0)
	return ease(progress, 0.5)  # 缓动曲线

# 【#005 验收反馈】生效的显示时间：谱面指定 > 0 用之，否则回落 duration（行为等价旧版）
func get_visible_time() -> float:
	return visible_time if visible_time > 0.0 else duration


# 更新位置/缩放/旋转（每帧由判定点调用）
func update_transform(current_time: float):
	# 【#006 R1】视觉寿命统一（Q5-A 定案，colucky 拍板）：
	#   tap/touch 判定即消失（judge() 已 queue_free，正常不会走到本分支）；
	#   hold 判定后保持可见至 hold_end_time 再消失（#004「t_hit+160ms 时间驱动」条款退役）
	if is_judged:
		if note_type == NoteType.HOLD and hold_end_time > 0.0 and current_time >= hold_end_time:
			queue_free()
		return
	var progress = get_progress(current_time)
	
	match note_type:
		NoteType.TRANSLATE:
			# 平移音符：从起始偏移移动到判定点
			# 【#002】只写自身局部偏移，判定点变换由父子链自动叠加（judge.position + 自身偏移）
			# 【#004】旋转 tap 经解析层置 start_offset/end_offset=ZERO（不飞行），此处自然停在判定点
			# 【#006】motion.translate 存在 → 走 TranslateMotion 采样（end≡ZERO 隐含）；
			#         未配置 → 既有 start_offset→end_offset 分支（零回归）
			var current_offset: Vector2
			if motion_translate != null:
				current_offset = motion_translate.sample_offset(current_time - hit_time, duration)
			else:
				current_offset = start_offset.lerp(end_offset, progress)
			position = current_offset
			scale = Vector2.ONE
			rotation = 0.0
			
		NoteType.SCALE:
			# 缩放音符：固定在判定点位置（局部坐标原点，父级变换由父子链叠加）
			position = Vector2.ZERO
			var current_scale_value = lerp(start_scale, end_scale, progress)
			scale = Vector2(current_scale_value, current_scale_value)
			rotation = 0.0
			# 调试打印（测试用）
			if progress > 0.99:
				print("缩放音符 - 进度: ", progress, " 缩放: ", scale)
			
		NoteType.ROTATE:
			# 【#004】旧 ROTATE 分支保留（枚举冻结 AC-13 不可删；已不再作为 base type——
			# 解析层把旧 type="rotate" 迁移为 TRANSLATE + motion_rotation）。
			# 此处仅作外部直连构造 ROTATE 音符时的兜底，保留旧行为。
			position = Vector2.ZERO
			scale = Vector2.ONE
			var current_angle = lerp(start_rotation_deg, end_rotation_deg, progress)
			rotation_degrees = current_angle
			# 应用透明度提示
			var alpha = get_rotate_alpha()
			modulate.a = alpha
		
		NoteType.TOUCH, NoteType.HOLD:
			# Touch 和 Hold 使用平移方式移动（只写自身偏移，父级变换由父子链叠加）
			var current_offset = start_offset.lerp(end_offset, progress)
			position = current_offset
			scale = Vector2.ONE
			rotation = 0.0
	
	# 【#004】motion 修饰层：旋转演出叠加（铁律①：本函数是变换唯一写者）
	# 时间偏移 = current_time - hit_time（判定前负、判定后正，与三锚点口径一致）；
	# 判定时刻（偏移 0）恒采样为 0°（锚点 A2，玩家读谱依据）。
	# 父级（判定点）rotation_keyframes 由引擎 Transform2D 父子链自动叠加，note 禁读父级（Q6 零耦合）。
	if motion_rotation != null:
		rotation_degrees = motion_rotation.sample_angle(current_time - hit_time)
	
	# 【#005】motion 修饰层：缩放演出叠加（铁律①：本函数是变换唯一写者）
	# 时间偏移 = current_time - hit_time（判定前负、判定后正）；判定时刻恒采样为 1.0（单硬锚点 A2）。
	# 大小是 scale 自身的视觉时钟（Q7 定案：由大变小校准感），无需额外亮度公式；
	# 均一 Vector2(s, s) 与 rotation 各自独立赋值、互不干扰（未来叠加天然成立）。
	if motion_scale != null:
		var s: float = motion_scale.sample_size(current_time - hit_time, duration)
		scale = Vector2(s, s)
	
	# 【#006】motion 修饰层：不透明度合成（铁律①：本函数是 transform/modulate 唯一写者）
	# 合成链（契约 v11.3 §12.1.3）：最终 alpha = 硬锁开关 × rotate 视觉时钟亮度 × opacity 渐显 × 包络 × 判定点不透明度。
	# 本节点只乘「音符自带因子」：rotate 亮度（有 motion_rotation 时）与 opacity 采样（有 motion_opacity 时）；
	# 判定点不透明度由父级 CanvasItem 层级自动乘法叠加（再乘一遍就是平方，不重复乘）。
	# 无任何 alpha motion → 不写 modulate.a（保持既有行为，27 音符零视觉回归）。
	var has_alpha_motion := motion_rotation != null or motion_opacity != null
	if has_alpha_motion:
		var alpha := 1.0
		if motion_rotation != null:
			alpha = get_rotate_alpha()  # 视觉时钟亮度（§4.4：0° 最亮、±90° 最暗、禁 wrap）
		if motion_opacity != null:
			alpha *= motion_opacity.sample_alpha(current_time - hit_time, duration)
		modulate.a = alpha


# ===== 旋转辅助函数（用于透明度提示）=====
# 【#004 §4.4】视觉时钟亮度：alpha = 0.2 + 0.8 × clamp(1 - |θ_raw|/90, 0, 1)
# θ_raw 禁 wrap：不做 ±360 环绕归约，直接用角度原始值——
# 亮度与「转到 0° 还剩多远」严格单调对应（0° 最亮 1.0，±90° 及以上最暗 0.2）。
# 旧 get_angle_diff()（含 360° 环绕处理）已按工单 §5 删除。
func get_rotate_alpha() -> float:
	var theta_raw := rotation_degrees
	return 0.2 + 0.8 * clampf(1.0 - absf(theta_raw) / 90.0, 0.0, 1.0)


# ===== Hold 音符专用方法 =====
# 更新长按填充进度，返回是否完成
# 【#003 改造】自启动：仲裁器驱动路径不置 is_touched（arbiter._attempt_press 只记 ACTIVE 状态），
# 首次调用即视为按住开始——保证 hold 进度（品红→绿）与完成判定在仲裁器下正常工作。
func update_hold_progress(current_time: float) -> bool:
	if not is_touched:
		is_touched = true
		touch_start_time = current_time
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


# ===== 跨 chart 清理（红线2：load_chart 切换时调用，断干净引用） =====
func teardown() -> void:
	judge_point = null
	special_state = false


# ===== 判定结果处理 =====
# 【#003】arbiter 经 note.on_judged 信号流出结果（不调用本方法）；
# 本方法保留为 legacy 视觉/日志路径（game_scene 接线：on_judged → judge()）。
# 【#003 批三】on_judged 落点：防重入 + 视觉反馈 + 转发判定点（legacy 路径，仲裁主链在 arbiter）
func judge(result: Dictionary) -> void:
	if is_judged:
		return  # 防止重复判定
	is_judged = true
	print("音符判定结果：", result.get("judgment", "?"), " (note_id=", result.get("note_id", "?"), ")")
	# 视觉反馈（黄闪/变色，纯视觉不参与判定）
	modulate = Color(1, 1, 0.6, 1)  # 命中泛黄，下一帧恢复由 update_transform 的 modulate 逻辑接管
	# 转发判定点（单向链无环：arbiter → note.on_judged → judge → forward_judgment → 成绩侧）
	if judge_point:
		judge_point.forward_judgment(result)
	# 【#006 R1】视觉寿命统一（Q5-A 定案）：tap/touch 判定即消失（反应更跟手）；
	# hold 不释放——保持可见至 hold_end_time，由 update_transform 在到达时刻 queue_free
	if note_type != NoteType.HOLD:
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
