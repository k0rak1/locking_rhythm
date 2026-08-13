# scripts/debug_visuals.gd
# ============================================================================
# 工单 #005 · 需求 C —— 纯视觉调试层（Debug Visuals）
# ----------------------------------------------------------------------------
# 职责边界（红线，务必遵守）：
#   · 纯视觉层：判定逻辑、输入层五字典全部只读不写
#   · 不修改任何音符 transform（update_transform 是唯一写者，铁律①）
#   · _draw 内禁止 add_child / 改节点树，只用 draw_* 系列（铁律③）
#   · 音符位置统一读取 note.global_position / global_scale / global_rotation
#     （#002 修复后的正确全局值，与音符实际渲染位置重合）
#   · 颜色参考 note.gd _ready 占位配色：tap 橙 / drag 淡蓝 / hold 淡紫
#   · 触摸可视化：遍历 TouchManager.active_touch_positions 画手指圆点
# ----------------------------------------------------------------------------
# 挂载方式：作为 game_scene 的子节点（顶层、z_index 置高），无需 autoload。
# 本层假定挂载点位于场景原点且无旋转/缩放（此时 local == global - offset），
# 若挂载点带位移，draw_* 仍会通过 _local() 做坐标换算，保证贴合。
# ============================================================================
extends Node2D

## 总开关：false 时整层静默（不收集、不绘制，性能零开销）。
@export var enabled := true

## 音符来源（优先级 1）：game_scene 中持有全部音符的容器节点。
## 留空则回退到优先级 2：场景组 "notes" 中的 Node2D。
@export var notes_root: NodePath

## 判定线（可选调试辅助）：全局 Y 坐标。不启用则不画。
@export var draw_judgment_line := false
@export var judgment_line_y := 0.0

## 视觉参数
@export var note_radius := 24.0        # 音符描边圆基准半径（px）
@export var outline_width := 2.0       # 音符描边宽度
@export var touch_radius := 14.0       # 手指圆点半径
@export var touch_outline_width := 3.0 # 手指圆点描边宽度

## 配色（对齐 note.gd _ready 占位配色）
## 【v3.2】@export_color 注解在 Godot 4 中不存在（只有 @export_color_no_alpha），
## 导致脚本编译失败、整个调试叠层从未生效（colucky 翻阅文件发现报错）→ 改 @export。
@export var color_tap := Color(1.0, 0.62, 0.18)       # 橙（tap 方块）
@export var color_touch := Color(0.2, 0.9, 1.0)       # 亮青（touch 菱形，与 note.gd 对齐）
@export var color_hold := Color(1.0, 0.25, 0.85)      # 品红（hold 长条）
@export var color_finger := Color(1.0, 1.0, 1.0, 0.85) # 手指点（原 color_touch，更名避让）
@export var color_judgment := Color(0.2, 1.0, 0.4, 0.6) # 判定线

var _touch_manager: Node = null
var _notes: Array = []
## 音符类型属性名探测顺序（兼容不同命名习惯）
var _note_type_props := ["note_type", "type", "note_kind"]


func _ready() -> void:
	# TouchManager 通常是 autoload，位于 /root/TouchManager；
	# 找不到也不报错（纯视觉层容错，缺触摸可视化其余功能照常）。
	if has_node("/root/TouchManager"):
		_touch_manager = get_node("/root/TouchManager")


func _process(_delta: float) -> void:
	if not enabled:
		return
	_collect_notes()
	queue_redraw()


# ============================================================================
# 音符收集（只读）
# ============================================================================

func _collect_notes() -> void:
	_notes.clear()
	var container: Node = null
	if notes_root != NodePath("") and has_node(notes_root):
		container = get_node(notes_root)
	if container != null:
		for child in container.get_children():
			if _is_note(child):
				_notes.append(child)
	else:
		# 回退：组 "notes" 中的 Node2D（容器本身若在该组且为 Node2D 会被过滤掉）
		_notes.assign(
			get_tree().get_nodes_in_group("notes").filter(
				func(n: Node) -> bool: return n is Node2D and not n.is_in_group("notes_container")
			)
		)


func _is_note(node: Node) -> bool:
	return node is Node2D and (node.is_in_group("note") or node.is_in_group("notes"))


func _get_note_type(note: Node2D) -> String:
	if note.has_method("get_note_type"):
		return String(note.get_note_type()).to_lower()
	# 项目内 Note 类枚举反查（class_name 全局注册，只读不写）：
	# Godot 4 中 String(枚举值) 只会得到 "0"~"4"，必须反查名字，
	# 否则 DRAG/HOLD 会被画成默认 tap 色（落地验证发现的缺陷，iteneo 修复）。
	# 用 find_key 按【值】反查而非 keys()[idx] 索引反查——
	# 索引反查依赖枚举从 0 连续，未来插入非连续值会静默错乱；按值反查天然免疫（miyelai 加固建议）。
	if note is Note:
		var type_name: String = Note.NoteType.find_key(note.note_type)
		if not type_name.is_empty():
			return type_name.to_lower()
	for prop in _note_type_props:
		if prop in note:
			var v = note.get(prop)
			if v != null:
				return String(v).to_lower()
	return "tap"  # 默认按 tap 处理，避免类型探测失败时空指针


# ============================================================================
# 绘制主入口（铁律③：此处只允许 draw_* 系列）
# ============================================================================

func _draw() -> void:
	if not enabled:
		return
	for note in _notes:
		_draw_note(note)
	_draw_touches()
	if draw_judgment_line:
		_draw_judgment_line()


# ---------- 坐标换算：全局 -> 本层本地（本层无旋转缩放时即为精确贴合） ----------

func _local(gpos: Vector2) -> Vector2:
	return gpos - global_position


# ---------- 音符可视化 ----------

func _draw_note(note: Node2D) -> void:
	var t := _get_note_type(note)
	var color := _color_for_type(t)
	var center := _local(note.global_position)
	var r := note_radius * _avg_scale(note)

	# 淡色底（便于识别重叠音符）+ 彩色描边圆
	draw_circle(center, r, Color(color, 0.12))
	draw_arc(center, r, 0.0, TAU, 48, color, outline_width, true)

	# 朝向指示线：使用 global_rotation（#002 修复后的正确全局值）
	var dir := Vector2.RIGHT.rotated(note.global_rotation)
	draw_line(center, center + dir * r, color, outline_width, true)

	# hold 长条：若音符暴露了世界坐标终点则补画（缺省静默跳过，不报错）
	if t == "hold" and "hold_end_position" in note:
		draw_line(center, _local(note.hold_end_position), color, outline_width * 0.7, true)


func _avg_scale(node: Node2D) -> float:
	# 取全局缩放均值，保证描边圆随音符缩放贴合（只读，不写回）
	return (absf(node.global_scale.x) + absf(node.global_scale.y)) * 0.5


func _color_for_type(t: String) -> Color:
	match t:
		"touch", "drag":          # 【v3.2】touch 更名；"drag" 兼容旧命名
			return color_touch
		"hold", "long", "long_note":
			return color_hold
		_:
			return color_tap


# ---------- 触摸可视化（只读 TouchManager.active_touch_positions） ----------

func _draw_touches() -> void:
	if _touch_manager == null:
		return
	if "active_touch_positions" not in _touch_manager:
		return
	var data = _touch_manager.get("active_touch_positions")
	if data is Dictionary:
		for key in data:
			var p: Vector2 = data[key]
			_draw_touch_dot(p)
	elif data is Array or data is PackedVector2Array:
		for p in data:
			_draw_touch_dot(p)


func _draw_touch_dot(gpos: Vector2) -> void:
	var center := _local(gpos)
	draw_circle(center, touch_radius, Color(color_finger, 0.25))
	draw_arc(center, touch_radius, 0.0, TAU, 32, color_finger, touch_outline_width, true)


# ---------- 可选判定线（近似：宽度用视口宽，供对齐目测） ----------

func _draw_judgment_line() -> void:
	var y := _local(Vector2(0.0, judgment_line_y)).y
	var w := get_viewport_rect().size.x
	draw_line(Vector2(-w, y), Vector2(w, y), color_judgment, 1.0, true)
