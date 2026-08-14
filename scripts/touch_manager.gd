# ============================================
# touch_manager.gd (AutoLoad 单例)
# 功能：触摸采集 + 触点归属账本（presses）+ 事件转发 arbiter
# #003 第二批改造：判定已上收 JudgmentArbiter，本类不再做任何判定。
# ============================================

extends Node

## 判定仲裁器引用（autoload；game_scene 可经 bind_arbiter 显式注入覆盖）
## 【v3.3.1】类型用 class_name JudgmentArbiter（避免 Node 类型调用 on_touch_* 静态报错）
var arbiter: JudgmentArbiter = null

# ===== 变量定义 =====

# 当前所有正在触摸的手指（调试/可视化用）
# {触摸ID: 触摸位置(Vector2)}
var active_touches: Dictionary = {}

# 活跃触摸位置（持续维护，供 debug_visuals 等可视化模块读取）
# {触摸ID: 触摸位置(Vector2)}
var active_touch_positions: Dictionary = {}

# 在位账本（AC-8 核心）：{触摸ID: {判定点: 按压计数}}
# arbiter 通过 press_ids / has_presence / consume_press 精确读取与扣除。
var presses: Dictionary = {}


func _ready():
	add_to_group("touch_manager")
	# 延迟一帧自动获取 arbiter（autoload 顺序无关）；不覆盖显式注入
	await get_tree().process_frame
	if arbiter == null:
		# 【v3.3.1】修复：&"..." 是 StringName，get_node_or_null 需要 NodePath；去掉 & 用字符串
		# 【v3.3.2】autoload 已改名 Arbiter（避免与 class_name JudgmentArbiter 同名遮蔽）
		# 【v3.3.5】双名探测：优先 /root/Arbiter，回退旧名 /root/JudgmentArbiter（编辑器缓存旧配置时兜底）
		arbiter = get_node_or_null("/root/Arbiter") as JudgmentArbiter
		if arbiter == null:
			arbiter = get_node_or_null("/root/JudgmentArbiter") as JudgmentArbiter


## 由 game_scene 显式注入 arbiter（防 autoload 顺序依赖）
func bind_arbiter(a: Node) -> void:
	arbiter = a


# 窗口失焦清理：让 arbiter 感知全部触点结束，再清空所有状态。
# （旧版转发 judge_point.on_touch_end；判定上收后转发 arbiter.on_touch_end）
func _notification(what):
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		for touch_id in active_touches.keys():
			if arbiter != null:
				arbiter.on_touch_end(int(touch_id), ChartClock.now())
		active_touches.clear()
		active_touch_positions.clear()
		presses.clear()


# ===== 输入处理（真实触摸采集） =====

# Godot内置函数：当发生输入事件时自动调用
func _input(event: InputEvent):
	# 只处理屏幕触摸事件
	if event is InputEventScreenTouch:
		if event.pressed:
			_collect_start(event.index, event.position)
		else:
			_collect_end(event.index)
	elif event is InputEventScreenDrag:
		# 真实设备拖动时更新位置（与模拟触摸同链）
		_collect_move(event.index, event.position)


# ===== 模拟触摸注入入口（工单 #005，供 debug_input 调用） =====

# 模拟：手指按下
func simulate_touch_start(touch_id: int, pos: Vector2):
	_collect_start(touch_id, pos)


# 模拟：手指移动（更新位置，用于可视化）
func simulate_touch_move(touch_id: int, pos: Vector2):
	_collect_move(touch_id, pos)


# 模拟：手指抬起（未登记 id 时 no-op，防幽灵 id）
func simulate_touch_end(touch_id: int):
	_collect_end(touch_id)


# ===== 采集核心（真实与模拟共用同一条链路） =====

# 采集：手指按下 → 登记坐标 + 记账 presses + 转发 arbiter
func _collect_start(touch_id: int, pos: Vector2):
	active_touches[touch_id] = pos                  # 记录到活跃触摸
	active_touch_positions[touch_id] = pos          # 记录位置（可视化用）
	
	# 触点归属：找到按下位置对应的判定点（存在未判音符的判定点才参与）
	var jp = find_judgepoint_at_position(pos)
	touch_down(touch_id, jp)
	
	# 转发 arbiter（其 _attempt_press 依赖 presses 已含本次 down —— 先记账后转发）
	if arbiter != null:
		arbiter.on_touch_start(touch_id, pos, ChartClock.now())


# 采集：手指移动（更新坐标；触点归属保持按下时决定，不随移动迁移）
func _collect_move(touch_id: int, pos: Vector2):
	if not active_touches.has(touch_id):
		return                                      # 未登记的手指，忽略
	active_touches[touch_id] = pos                  # 更新活跃触摸位置
	active_touch_positions[touch_id] = pos          # 更新可视化位置


# 采集：手指抬起（幽灵 end 防御：未登记过的 end 一律忽略，不碰账本不转发）
func _collect_end(touch_id: int):
	if not active_touches.has(touch_id):
		return                                      # 幽灵 end，忽略（对合法输入零行为变化）
	active_touches.erase(touch_id)                  # 从活跃触摸中移除
	active_touch_positions.erase(touch_id)          # 清理可视化位置
	touch_up(touch_id)                              # 扣账（幂等）
	if arbiter != null:
		arbiter.on_touch_end(touch_id, ChartClock.now())


# ===== 在位账本 API（AC-8：per-touch 精确扣除，禁止 max(0,) 兜底作终态） =====

# 手指按下记账：presses[tid][jp] += 1（判定点为空时不记账）
func touch_down(touch_id: int, judge_point: Object):
	if judge_point == null:
		return
	if not presses.has(touch_id):
		presses[touch_id] = {}
	presses[touch_id][judge_point] = presses[touch_id].get(judge_point, 0) + 1


# 手指抬起扣账（幂等）：presses 无 tid 直接 return（幽灵 up）；
# 按 tid 精确 -1，计数 ≤0 清除该 jp 条目；tid 下全空则删 tid。
func touch_up(touch_id: int):
	if not presses.has(touch_id):
		return
	var per_jp: Dictionary = presses[touch_id]
	for jp in per_jp.keys():
		var c: int = per_jp[jp] - 1
		if c <= 0:
			per_jp.erase(jp)
		else:
			per_jp[jp] = c
	if per_jp.is_empty():
		presses.erase(touch_id)


# 精确消费一次按压（arbiter tap 判定后调用）：无记录/计数不足 → false，绝不钳制
func consume_press(judge_point: Object, touch_id: int) -> bool:
	if not presses.has(touch_id):
		return false
	var per_jp: Dictionary = presses[touch_id]
	if not per_jp.has(judge_point):
		return false
	var c: int = per_jp[judge_point] - 1
	if c <= 0:
		per_jp.erase(judge_point)
		if per_jp.is_empty():
			presses.erase(touch_id)
	else:
		per_jp[judge_point] = c
	return true


# 该手指在该判定点是否有在位按压（count > 0）
func has_presence(judge_point: Object, touch_id: int) -> bool:
	return presses.has(touch_id) and presses[touch_id].get(judge_point, 0) > 0


# 该判定点上全部在位手指 id
func press_ids(judge_point: Object) -> Array:
	var ids: Array = []
	for tid in presses:
		if presses[tid].get(judge_point, 0) > 0:
			ids.append(tid)
	return ids


# 全账本总按压计数（测试/对账用）
func press_total() -> int:
	var total := 0
	for tid in presses:
		for jp in presses[tid]:
			total += presses[tid][jp]
	return total


# 全量清账（load_chart 时调用，红线2）
func reset() -> void:
	presses.clear()
	active_touches.clear()
	active_touch_positions.clear()


# ===== 辅助函数 =====

# 根据屏幕触摸位置，找到应该归属的判定点
# 参数 screen_pos: 触摸位置的屏幕坐标
# 返回值: 找到的判定点对象，如果没有则返回 null
func find_judgepoint_at_position(screen_pos: Vector2) -> JudgePoint:
	# 收集所有有待判定音符的判定点（has_judgeable_notes：存在未判音符）
	var judgeable_points: Array[JudgePoint] = []
	
	# 从场景树中获取所有属于 "judge_points" 组的节点
	for point in get_tree().get_nodes_in_group("judge_points"):
		if point.has_method("has_judgeable_notes") and point.has_judgeable_notes():
			judgeable_points.append(point)
	
	# 按距离优先级排序：触摸位置越近的判定点，优先级越高
	# 这样当多个判定点重叠时，会选择最近的那个
	judgeable_points.sort_custom(func(a, b):
		return a.global_position.distance_to(screen_pos) < b.global_position.distance_to(screen_pos)
	)
	
	# 返回最近的判定点，如果没有则返回 null
	return judgeable_points[0] if judgeable_points.size() > 0 else null
