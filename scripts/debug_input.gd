# ============================================
# debug_input.gd (AutoLoad 单例) —— 工单 #005
# 功能：桌面端测试输入模拟层
#       - 鼠标左键 = 手指（按下/拖动/松开）
#       - 键盘多指 = 九根独立虚拟手指（多押测试），三套布局任选：
#           ① 主键盘顶排 1~9
#           ② 小键盘 1~9（台式机有数字小键盘者）
#           ③ 字母区中间排 ASDFGHJKL（无小键盘的笔记本友好）
# 红线：与真实触摸共用同一条 采集→转发→仲裁 链路
#       （经 TouchManager.simulate_touch_* 注入采集核心），
#       不新增判定旁路、不碰判定逻辑。
# 开关：debug 构建默认开启，正式构建关闭（零注入零开销）；
#       可用 ProjectSettings("debug/desktop_input_simulation") 手动覆盖（测试逃生通道）。
# ============================================

extends Node

# 全局开关：默认跟随 debug 构建，但允许构建时/启动参数手动覆盖（miyelai 条件 3）
var enabled: bool = ProjectSettings.get_setting("debug/desktop_input_simulation", OS.is_debug_build())

# 鼠标模拟手指 ID（1000，与 arbiter ID 空间隔离对齐：真实触摸 0~9 / 鼠标 ≥1000 / 虚拟手指 ≥2000）
const MOUSE_FINGER_ID: int = 1000

# 虚拟手指九宫格位置（屏幕归一化坐标 0~1）
const KEY_GRID_POSITIONS: Array[Vector2] = [
	Vector2(0.25, 0.25), Vector2(0.50, 0.25), Vector2(0.75, 0.25),
	Vector2(0.25, 0.50), Vector2(0.50, 0.50), Vector2(0.75, 0.50),
	Vector2(0.25, 0.75), Vector2(0.50, 0.75), Vector2(0.75, 0.75),
]

# 虚拟手指 ID 基址（2000~2008，避开真实触摸 0~9 + 鼠标 1000 段——arbiter ID 空间隔离）
const VIRTUAL_FINGER_BASE: int = 2000

# 鼠标左键当前是否按下
var mouse_down: bool = false

# 已按下的虚拟手指集合 {finger_id: true}
var virtual_fingers_down: Dictionary = {}


func _ready():
	add_to_group("debug_input")


# 窗口失焦时清理模拟状态（返工 2：防"键还按着但手指没了"状态错位）
func _notification(what):
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		mouse_down = false
		virtual_fingers_down.clear()


# Godot内置函数：输入事件入口（debug 专用）
func _input(event: InputEvent):
	# 设计意图（miyelai 边界 d 决策）：本函数【故意】不调 set_input_as_handled——
	# debug 构建里鼠标必须还能点 UI / 编辑器，模拟触摸只在有触摸监听的场景生效。
	# 切勿"好心"加 set_input_as_handled，那会破坏鼠标双用途。
	#
	# 【前向契约 · 三条锁死】（miyelai 终审裁定）
	# 1. 任何场景不得静默引入"同一交互元素同时响应鼠标点击 + 触摸监听"的双路径；
	# 2. 未来若出现此类场景，走 per-element 的 opt-out（该元素不参与模拟注入），
	#    不得改为全局 set_input_as_handled；
	# 3. 此契约随本注释一并落盘，改动本函数前必须重读。
	# 开关关闭时直接返回，正式构建零注入
	if not enabled:
		return

	# ----- 鼠标模拟手指 -----
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				mouse_down = true
				TouchManager.simulate_touch_start(MOUSE_FINGER_ID, event.position)
			else:
				mouse_down = false
				TouchManager.simulate_touch_end(MOUSE_FINGER_ID)
		return

	if event is InputEventMouseMotion:
		# 鼠标按住左键拖动时更新位置（供可视化，drag 在位判定不依赖坐标）
		if mouse_down:
			TouchManager.simulate_touch_move(MOUSE_FINGER_ID, event.position)
		return

	# ----- 键盘 1~9 模拟多指 -----
	if event is InputEventKey and not event.echo:
		var idx: int = _key_to_finger_index(event.keycode)
		if idx >= 0:
			var finger_id: int = VIRTUAL_FINGER_BASE + idx
			if event.pressed and not virtual_fingers_down.has(finger_id):
				virtual_fingers_down[finger_id] = true
				TouchManager.simulate_touch_start(finger_id, _virtual_finger_position(idx))
			elif not event.pressed and virtual_fingers_down.has(finger_id):
				virtual_fingers_down.erase(finger_id)
				TouchManager.simulate_touch_end(finger_id)
		return


# 键盘 keycode → 虚拟手指索引（0~8），非布局键返回 -1
# 三套布局：① 主键盘顶排 1~9 ② 小键盘 1~9 ③ 字母区中间排 ASDFGHJKL
func _key_to_finger_index(keycode: Key) -> int:
	# 布局①：主键盘顶排 1~9
	if keycode >= KEY_1 and keycode <= KEY_9:
		return keycode - KEY_1
	# 布局②：小键盘 1~9
	if keycode >= KEY_KP_1 and keycode <= KEY_KP_9:
		return keycode - KEY_KP_1
	# 布局③：字母区中间排 ASDFGHJKL（恰好 9 键）
	var letters: Array[Key] = [KEY_A, KEY_S, KEY_D, KEY_F, KEY_G, KEY_H, KEY_J, KEY_K, KEY_L]
	return letters.find(keycode)


# 虚拟手指屏幕位置（九宫格）
func _virtual_finger_position(idx: int) -> Vector2:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	return KEY_GRID_POSITIONS[idx] * viewport_size
