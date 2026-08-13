# tests/test_judgment_arbiter.gd
# ============================================================================
# JudgmentArbiter 判定仲裁器测试（#003 第一批，11 组用例 G01~G11）
# 运行：
#   godot --headless --path <项目根> --script res://tests/test_judgment_arbiter.gd
# 预期：11/11 全绿（通过则退出码 0，失败退出码 1）
#
# 说明：本测试不依赖项目 autoload（TouchManager/ChartClock 均以 mock 注入），
#       判定器所需 TouchManager 目标接口由 MockTouchSource 实现——
#       该实现即第二批 touch_manager.gd 的 presses 账本蓝本。
# ============================================================================
extends SceneTree

const JudgmentArbiter = preload("res://scripts/judgment_arbiter.gd")

var _failures: Array = []
var _passed := 0
var _total := 0

# ---- mock：Note（arbiter 所需目标接口 + on_judged 信号）----
class MockNote:
	extends RefCounted

	signal on_judged(result)
	var note_type = "translate"
	var hit_time: float = 0.0
	var duration: float = 1.0
	var required_hold_time: float = 0.0
	var current_fill: float = 0.0
	func update_hold_progress(t: float) -> bool:
		if required_hold_time <= 0.0:
			current_fill = 1.0
			return true
		current_fill = clampf((t - hit_time) / required_hold_time, 0.0, 1.0)
		return current_fill >= 1.0

class MockJudgePoint:
	extends RefCounted
	var id: int = 0
	var current_notes: Array = []

# ---- mock：TouchManager（第二批改造蓝本：presses 在位账本 + 精确扣除）----
class MockTouchSource:
	extends RefCounted
	var presses: Dictionary = {}        # {touch_id: {judge_point: int}} 在位账本
	var active_touches: Dictionary = {} # {touch_id: Vector2}
	var _hit_target: Object = null
	func _init(hit_target: Object = null):
		_hit_target = hit_target
	func set_hit_target(o: Object) -> void:
		_hit_target = o
	func touch_down(tid: int, jp: Object) -> void:
		active_touches[tid] = Vector2.ZERO
		if not presses.has(tid):
			presses[tid] = {}
		presses[tid][jp] = int(presses[tid].get(jp, 0)) + 1
	func touch_up(tid: int) -> void:
		active_touches.erase(tid)
		if not presses.has(tid):
			return  # 幽灵 up 幂等
		for jp in presses[tid].keys():
			var c: int = int(presses[tid][jp])
			if c > 0:
				presses[tid][jp] = c - 1  # 精确 -1，不兜底成负
		var jps_to_erase: Array = []
		for jp in presses[tid].keys():
			if int(presses[tid][jp]) <= 0:
				jps_to_erase.append(jp)
		for jp in jps_to_erase:
			presses[tid].erase(jp)
		if presses[tid].is_empty():
			presses.erase(tid)
	func consume_press(jp: Object, tid: int) -> bool:
		if not presses.has(tid) or not presses[tid].has(jp):
			return false
		var c: int = int(presses[tid][jp])
		if c <= 0:
			return false  # 精确扣除，禁止 max(0,) 兜底作终态
		presses[tid][jp] = c - 1
		return true
	func has_presence(jp: Object, tid: int) -> bool:
		return presses.has(tid) and int(presses[tid].get(jp, 0)) > 0
	func press_ids(jp: Object) -> Array:
		var out: Array = []
		for tid in presses:
			if int(presses[tid].get(jp, 0)) > 0:
				out.append(tid)
		return out
	func find_judgepoint_at_position(pos: Vector2) -> Object:
		return _hit_target
	func press_total() -> int:
		var total := 0
		for tid in presses:
			for jp in presses[tid]:
				total += int(presses[tid][jp])
		return total

func _initialize() -> void:
	print("=== JudgmentArbiter 测试（G01~G11）===")
	_test_g01_register_clear()
	_test_g02_miss_timeout()
	_test_g03_tap_grades()
	_test_g04_ledger_balance()
	_test_g05_hold()
	_test_g06_special_wall()
	_test_g07_special_reentrant()
	_test_g08_deferred_flush()
	_test_g09_ghost_up()
	_test_g10_id_isolation()
	_test_g11_type_normalize()
	print("---")
	print("断言通过: %d / %d" % [_passed, _total])
	if _failures.is_empty():
		print("RESULT: ALL GREEN (11/11)")
		quit(0)
	else:
		print("RESULT: %d FAILURES" % _failures.size())
		for f in _failures:
			print("  [FAIL] ", f)
		quit(1)

func _check(cond: bool, msg: String) -> void:
	_total += 1
	if cond:
		_passed += 1
		print("  [PASS] ", msg)
	else:
		_failures.append(msg)
		print("  [FAIL] ", msg)

# ---- G01 注册/清账 ----
func _test_g01_register_clear() -> void:
	print("G01 注册/清账")
	var arb := JudgmentArbiter.new()
	var jp := MockJudgePoint.new()
	jp.id = 0
	var n1 := MockNote.new(); n1.note_type = "translate"; n1.hit_time = 1.0
	var n2 := MockNote.new(); n2.note_type = "hold"; n2.hit_time = 2.0
	var n3 := MockNote.new(); n3.note_type = "touch"; n3.hit_time = 3.0
	jp.current_notes = [n1, n2, n3]
	_check(arb.register_judge_point(jp) == 3, "G01 注册 3 条")
	_check(arb.registry_size() == 3, "G01 registry_size == 3")
	_check(arb.note_id_of(n1) == 1 and arb.note_id_of(n2) == 2 and arb.note_id_of(n3) == 3, "G01 note_id 自增 1/2/3")
	_check(arb.register_judge_point(jp) == 0, "G01 重复注册幂等（0 新增）")
	_check(arb.registry_size() == 3, "G01 重复注册后仍 3")
	arb.clear()
	_check(arb.registry_size() == 0 and arb.pending_count() == 0, "G01 clear 后全清")
	arb.teardown()
	_check(arb.registry_size() == 0 and arb.get_touch_source() == null, "G01 teardown 清理 touch_source")
	arb.free()

# ---- G02 miss 超时 + 幂等 ----
func _test_g02_miss_timeout() -> void:
	print("G02 miss 超时+幂等")
	var arb := JudgmentArbiter.new()
	var jp := MockJudgePoint.new()
	var n := MockNote.new(); n.note_type = "translate"; n.hit_time = 0.0
	jp.current_notes = [n]
	arb.register_judge_point(jp)
	var results: Array = []
	arb.note_judged.connect(func(r): results.append(r))
	arb.tick(0.1)
	_check(results.is_empty(), "G02 窗口内（未超时）不 miss")
	arb.tick(0.21)
	_check(results.size() == 1, "G02 超时（hit+200ms）miss 一次")
	_check(results[0]["judgment"] == "miss", "G02 judgment == miss")
	_check(results[0]["note_id"] == 1, "G02 结果带 note_id")
	arb.tick(0.5)
	arb.tick(1.0)
	_check(results.size() == 1, "G02 miss 幂等（不重复发）")
	arb.free()

# ---- G03 tap 分级 ----
func _test_g03_tap_grades() -> void:
	print("G03 tap 分级")
	var arb := JudgmentArbiter.new()
	var src := MockTouchSource.new()
	arb.set_touch_source(src)
	var jp := MockJudgePoint.new(); jp.id = 0
	var n := MockNote.new(); n.note_type = "translate"; n.hit_time = 1.0
	jp.current_notes = [n]
	arb.register_judge_point(jp)
	var results: Array = []
	var note_signals: Array = []
	n.on_judged.connect(func(r): note_signals.append(r))
	arb.note_judged.connect(func(r): results.append(r))
	# perfect：dt = 50ms
	src.touch_down(1, jp)
	arb.tick(1.05)
	_check(results.size() == 1 and results[0]["judgment"] == "perfect", "G03 dt=50ms → perfect")
	_check(results[0]["type"] == "TRANSLATE", "G03 type 归一化 TRANSLATE")
	_check(results[0]["press_id"] == 1, "G03 绑定手指 1")
	_check(results[0]["residual"] == 0.0, "G03 tap residual 0")
	_check(note_signals.size() == 1, "G03 note.on_judged 流出")
	_check(src.press_total() == 0, "G03 tap 判后账本归零（consume 平衡）")
	# good：新手指 dt = 100ms
	var n2 := MockNote.new(); n2.note_type = "scale"; n2.hit_time = 2.0
	var jp2 := MockJudgePoint.new(); jp2.id = 1; jp2.current_notes = [n2]
	arb.register_judge_point(jp2)
	src.touch_down(2, jp2)
	arb.tick(2.1)
	_check(results.size() == 2 and results[1]["judgment"] == "good", "G03 dt=100ms → good")
	_check(results[1]["type"] == "SCALE", "G03 SCALE 归一化")
	# 事件入口完整链路：采集链记账 → on_touch_start → 判定
	var n3 := MockNote.new(); n3.note_type = "flick"; n3.hit_time = 3.0
	var jp3 := MockJudgePoint.new(); jp3.id = 2; jp3.current_notes = [n3]
	arb.register_judge_point(jp3)
	src.set_hit_target(jp3)
	src.touch_down(7, jp3)
	arb.on_touch_start(7, Vector2.ZERO, 3.04)
	arb.flush()
	_check(results.size() == 3 and results[2]["judgment"] == "perfect", "G03 on_touch_start 链路判定")
	_check(results[2]["press_id"] == 7, "G03 事件链路绑定手指 7")
	_check(results[2]["type"] == "FLICK", "G03 flick 归一化")
	arb.free()

# ---- G04 账本平衡（per-touch 精确扣除，禁止 max(0,) 兜底）----
func _test_g04_ledger_balance() -> void:
	print("G04 账本平衡")
	var src := MockTouchSource.new()
	var jp := MockJudgePoint.new(); jp.id = 0
	src.touch_down(1, jp)
	_check(src.press_total() == 1, "G04 down 后 1")
	src.touch_up(1)
	_check(src.press_total() == 0, "G04 up 后 0")
	src.touch_up(1)
	_check(src.press_total() == 0, "G04 重复 up 幂等")
	src.touch_down(2, jp)
	_check(src.consume_press(jp, 2), "G04 consume 成功")
	_check(src.press_total() == 0, "G04 consume 后 0")
	src.touch_up(2)
	_check(src.press_total() == 0, "G04 consume 后 up 不欠账（非负）")
	_check(not src.consume_press(jp, 99), "G04 consume 未知手指 false（不兜底）")
	_check(src.press_total() == 0, "G04 空 consume 不产生负数")
	src.touch_down(3, jp)
	src.touch_down(4, jp)
	src.touch_up(3)
	_check(src.press_total() == 1, "G04 多指 up 只清自己")
	_check(src.has_presence(jp, 4), "G04 手指 4 仍在位")
	src.touch_up(4)
	_check(src.press_total() == 0, "G04 全部清空")

# ---- G05 hold 完成 + 残余点 ----
func _test_g05_hold() -> void:
	print("G05 hold 完成+残余点")
	var arb := JudgmentArbiter.new()
	var src := MockTouchSource.new()
	arb.set_touch_source(src)
	var jp := MockJudgePoint.new(); jp.id = 0
	var n := MockNote.new(); n.note_type = "hold"; n.hit_time = 0.0; n.required_hold_time = 2.0
	jp.current_notes = [n]
	arb.register_judge_point(jp)
	var results: Array = []
	arb.note_judged.connect(func(r): results.append(r))
	src.touch_down(1, jp)
	arb.tick(0.0)
	_check(arb.state_of(n) == JudgmentArbiter.RecState.ACTIVE, "G05 hold 按下启动 ACTIVE")
	arb.tick(1.5)
	_check(results.is_empty(), "G05 未完成不发结果")
	src.touch_up(1)
	arb.on_touch_end(1, 1.96)  # 距完成 0.04s ≤ 40ms
	arb.flush()
	_check(results.size() == 1, "G05 提前 40ms 松手 → 出结果")
	_check(results[0]["judgment"] == "success", "G05 40ms 宽容判成功")
	_check(results[0]["residual"] == 0.0, "G05 成功残余点 0")
	# 残余点场景：中途松手（距完成 >40ms）→ miss + residual = 1 − 进度
	var n2 := MockNote.new(); n2.note_type = "hold"; n2.hit_time = 3.0; n2.required_hold_time = 2.0
	var jp2 := MockJudgePoint.new(); jp2.id = 1; jp2.current_notes = [n2]
	arb.register_judge_point(jp2)
	src.touch_down(5, jp2)
	arb.tick(3.0)
	arb.tick(4.0)  # fill = 0.5
	src.touch_up(5)
	arb.on_touch_end(5, 4.0)
	arb.flush()
	_check(results.size() == 2, "G05 残余点场景出结果")
	_check(results[1]["judgment"] == "miss", "G05 中途松手 miss")
	_check(absf(results[1]["residual"] - 0.5) < 0.001, "G05 残余点 1−0.5 = 0.5")
	arb.free()

# ---- G06 special 承重墙（不判定/不消费/不残留/不发信号）----
func _test_g06_special_wall() -> void:
	print("G06 special 承重墙")
	var arb := JudgmentArbiter.new()
	var src := MockTouchSource.new()
	arb.set_touch_source(src)
	var jp := MockJudgePoint.new(); jp.id = 0
	var n_special := MockNote.new(); n_special.note_type = "translate"; n_special.hit_time = 0.0
	var n_normal := MockNote.new(); n_normal.note_type = "translate"; n_normal.hit_time = 1.0
	jp.current_notes = [n_special, n_normal]
	arb.register_judge_point(jp)
	arb.mark_special(n_special)
	var results: Array = []
	arb.note_judged.connect(func(r): results.append(r))
	src.touch_down(1, jp)
	arb.tick(0.05)  # special 窗口内但被跳过；普通音符 dt 不在窗口
	_check(results.is_empty(), "G06 special 不发结果")
	_check(arb.pending_count() == 0, "G06 special 无残留 pending")
	_check(src.press_total() == 1, "G06 special 不消费账本")
	_check(arb.state_of(n_special) == JudgmentArbiter.RecState.SPECIAL, "G06 special 状态标记")
	arb.tick(5.0)  # 超时扫描也跳过 special
	_check(results.size() == 1, "G06 普通音符正常 miss，special 不参与")
	_check(results[0]["note_id"] == arb.note_id_of(n_normal), "G06 结果只来自普通音符")
	_check(arb.pending_count() == 0, "G06 flush 后 pending 空")
	arb.free()

# ---- G07 special 可重入 ----
func _test_g07_special_reentrant() -> void:
	print("G07 special 可重入")
	var arb := JudgmentArbiter.new()
	var src := MockTouchSource.new()
	arb.set_touch_source(src)
	var jp := MockJudgePoint.new(); jp.id = 0
	var n := MockNote.new(); n.note_type = "hold"; n.hit_time = 0.0; n.required_hold_time = 1.0
	jp.current_notes = [n]
	arb.register_judge_point(jp)
	var results: Array = []
	arb.note_judged.connect(func(r): results.append(r))
	arb.mark_special(n)
	arb.mark_special(n)  # 重复置位
	_check(arb.state_of(n) == JudgmentArbiter.RecState.SPECIAL, "G07 重复 mark 稳定 SPECIAL")
	src.touch_down(1, jp)
	arb.tick(0.5)
	arb.tick(1.5)
	arb.tick(2.5)  # 重复 tick
	_check(results.is_empty(), "G07 重复 tick 无结果")
	_check(src.press_total() == 1, "G07 账本未被消费")
	arb.unmark_special(n)
	_check(arb.state_of(n) == JudgmentArbiter.RecState.PENDING, "G07 unmark 恢复 PENDING")
	arb.tick(2.5)
	_check(results.size() == 1 and results[0]["judgment"] == "miss", "G07 unmark 后超时 miss")
	arb.free()

# ---- G08 延迟 flush（红线1：回调时刻 pending 恒为 0）----
func _test_g08_deferred_flush() -> void:
	print("G08 延迟 flush（红线1）")
	var arb := JudgmentArbiter.new()
	var src := MockTouchSource.new()
	arb.set_touch_source(src)
	var jp := MockJudgePoint.new(); jp.id = 0
	var n := MockNote.new(); n.note_type = "translate"; n.hit_time = 0.0
	jp.current_notes = [n]
	arb.register_judge_point(jp)
	var pending_observed: Array = []
	arb.note_judged.connect(func(r):
		pending_observed.append(arb.pending_count())
	)
	src.touch_down(1, jp)
	arb.tick(0.05)
	arb.flush()
	_check(pending_observed.size() == 1, "G08 收到 1 次回调")
	_check(pending_observed[0] == 0, "G08 回调时刻 pending == 0（红线1）")
	arb.flush()
	_check(arb.pending_count() == 0, "G08 空 flush 幂等")
	arb.free()

# ---- G09 幽灵 up 幂等（重复 up 不重复扣、不误清他人）----
func _test_g09_ghost_up() -> void:
	print("G09 幽灵 up 幂等")
	var src := MockTouchSource.new()
	var jp := MockJudgePoint.new(); jp.id = 0
	var jp2 := MockJudgePoint.new(); jp2.id = 1
	src.touch_down(1, jp)
	src.touch_down(1, jp2)
	_check(src.press_total() == 2, "G09 手指 1 两处记账")
	src.touch_up(1)
	_check(src.press_total() == 0, "G09 首次 up 全清")
	src.touch_up(1)
	_check(src.press_total() == 0, "G09 幽灵 up 幂等")
	src.touch_down(2, jp)
	src.touch_up(1)  # 幽灵 up 手指 1
	_check(src.press_total() == 1, "G09 幽灵 up 不误清他人")
	_check(src.has_presence(jp, 2), "G09 手指 2 仍在位")
	src.touch_up(2)
	_check(src.press_total() == 0, "G09 收尾清账")

# ---- G10 ID 空间隔离 ----
func _test_g10_id_isolation() -> void:
	print("G10 ID 隔离")
	_check(JudgmentArbiter.id_space_of(0) == "real", "G10 id 0 real")
	_check(JudgmentArbiter.id_space_of(9) == "real", "G10 id 9 real")
	_check(JudgmentArbiter.id_space_of(10) == "unknown", "G10 id 10 不在真实段")
	_check(JudgmentArbiter.id_space_of(1000) == "mouse", "G10 id 1000 mouse")
	_check(JudgmentArbiter.id_space_of(1999) == "mouse", "G10 id 1999 mouse")
	_check(JudgmentArbiter.id_space_of(2000) == "virtual", "G10 id 2000 virtual")
	# 功能隔离：真实手指与鼠标手指同时判不同音符，各自绑定
	var arb := JudgmentArbiter.new()
	var src := MockTouchSource.new()
	arb.set_touch_source(src)
	var jp := MockJudgePoint.new(); jp.id = 0
	var n1 := MockNote.new(); n1.note_type = "translate"; n1.hit_time = 1.0
	var n2 := MockNote.new(); n2.note_type = "translate"; n2.hit_time = 1.05
	jp.current_notes = [n1, n2]
	arb.register_judge_point(jp)
	var results: Array = []
	arb.note_judged.connect(func(r): results.append(r))
	src.touch_down(1, jp)
	src.touch_down(1000, jp)
	arb.tick(1.01)
	_check(results.size() == 2, "G10 双空间手指同时判定")
	var by_press := {}
	for r in results:
		by_press[r["press_id"]] = r["judgment"]
	_check(by_press.has(1) and by_press.has(1000), "G10 两空间手指各自绑定")
	_check(by_press[1] == "perfect" and by_press[1000] == "perfect", "G10 各自 perfect")
	arb.free()

# ---- G11 type 归一化 + 无数值路径 ----
func _test_g11_type_normalize() -> void:
	print("G11 type 归一化+无数值路径")
	_check(JudgmentArbiter.normalize_type("translate") == "TRANSLATE", "G11 translate")
	_check(JudgmentArbiter.normalize_type("move") == "TRANSLATE", "G11 move 别名")
	_check(JudgmentArbiter.normalize_type("rotation") == "ROTATE", "G11 rotation")
	_check(JudgmentArbiter.normalize_type("scale") == "SCALE", "G11 scale")
	_check(JudgmentArbiter.normalize_type("touch") == "TOUCH", "G11 touch")
	_check(JudgmentArbiter.normalize_type("hold") == "HOLD", "G11 hold")
	_check(JudgmentArbiter.normalize_type("flick") == "FLICK", "G11 flick")
	_check(JudgmentArbiter.normalize_type("FLICK") == "FLICK", "G11 大写直通")
	_check(JudgmentArbiter.normalize_type(0) == "TRANSLATE", "G11 枚举0→TRANSLATE")
	_check(JudgmentArbiter.normalize_type(3) == "TOUCH", "G11 枚举3→TOUCH")
	_check(JudgmentArbiter.normalize_type(-1) == "", "G11 负数拒收")
	_check(JudgmentArbiter.normalize_type(99) == "", "G11 越界拒收")
	_check(JudgmentArbiter.normalize_type("unknown") == "", "G11 未知字符串拒收")
	# 行为等价：字符串注册与枚举注册判定一致；非法类型静默不判不发
	var arb := JudgmentArbiter.new()
	var src := MockTouchSource.new()
	arb.set_touch_source(src)
	var jp := MockJudgePoint.new(); jp.id = 0
	var n_str := MockNote.new(); n_str.note_type = "translate"; n_str.hit_time = 0.0
	var n_enum := MockNote.new(); n_enum.note_type = 0; n_enum.hit_time = 1.0
	var n_bad := MockNote.new(); n_bad.note_type = "bogus"; n_bad.hit_time = 2.0
	jp.current_notes = [n_str, n_enum, n_bad]
	arb.register_judge_point(jp)
	var results: Array = []
	arb.note_judged.connect(func(r): results.append(r))
	src.touch_down(1, jp)
	src.touch_down(2, jp)
	arb.tick(0.05)  # n_str 用手指 1 → perfect
	arb.tick(1.05)  # n_enum 用手指 2 → perfect
	arb.tick(3.0)   # 超时扫描：n_bad 静默
	_check(results.size() == 2, "G11 仅两个有效音符出结果")
	_check(results[0]["type"] == "TRANSLATE" and results[1]["type"] == "TRANSLATE", "G11 字符串/枚举路径归一化一致")
	_check(arb.note_id_of(n_bad) >= 0, "G11 非法类型仍占位（不丢）")
	var bad_has_result := false
	for r in results:
		if arb.note_id_of(n_bad) == r["note_id"]:
			bad_has_result = true
	_check(not bad_has_result, "G11 非法类型无结果（静默）")
	arb.free()
