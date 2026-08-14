# scripts/judgment_arbiter.gd
# ============================================================================
# JudgmentArbiter —— 判定仲裁器（#003 第一批）
#
# 职责：把判定逻辑从 judge_point 上收为独立判定器，作为新增 autoload 挂载
#       （project.godot 追加，第三批接线）。
#
# 契约：v11 + #003 附录
#   · 判定窗口：tap ±80ms perfect / ±160ms good；
#     touch [hit_time, hit_time+0.080] perfect-only（在位检测，无 good）；
#     hold 按下启动 + 40ms 提前松手宽容（距完成 ≤40ms 松手仍判成功）；
#     miss = hit+200ms 超时（hold 特判：未启动按 hit+200ms，进行中按完成+200ms）
#   · AC-7  touch 在位终态：按住的手指跨进窗口即判，无需重新按下
#            （colucky"按住 A 一路吃 42/46/50"链路由 _step_reconcile 每帧扫描保证）
#   · AC-8  在位账本 per-touch 精确扣除，禁止 max(0,) 兜底作终态
#   · AC-9  special 是运行时状态标记（mark_special/unmark_special）：
#            无副作用 / 可重入 / 不判定 / 不消费 / 不残留 / 不发信号
#   · AC-11 幽灵 end 幂等：重复 up 不重复扣、不误清他人（账本按 touch_id 精确扣除）
#   · AC-12 判定与具体手指绑定（每条记录持有 press_id）
#   · AC-13 谱面 type 全字符串键：TYPE_ALIASES 归一化，仲裁一律走字符串键，
#            无枚举数值落盘路径（对象内枚举仅用于恢复键名）
#   · #001  时间源唯一：本判定器不自累加 clock，所有入口接收调用方注入的 now
#            （调用方保证 now 来自 ChartClock.now()）
#
# 四步判定主循环 tick(now)：
#   1) 全扫描超时（miss）
#   2) tap 判定（TRANSLATE/ROTATE/SCALE/FLICK：在位跨窗即判，判后 consume 一次按下）
#   3) hold 判定（按下启动 + 进度推进 + 完成判定）
#   4) 对账（TOUCH 在位终态 AC-7 + 残余点 1−完成进度）
# 延迟 flush：_pending 先清空再 emit（红线1），回调时刻 pending 恒为 0。
# 单向链：arbiter → note.on_judged → judge_point（无环，judge_point 不反向持有 note）。
#
# ---- 所需 TouchManager 目标接口（第二批按此改造 touch_manager.gd）----
#   var presses: Dictionary                # {touch_id: {judge_point: int}} 在位账本
#   var active_touches: Dictionary         # {touch_id: Vector2}（v3.2 已有）
#   func find_judgepoint_at_position(pos) -> JudgePoint   # v3.2 已有
#   func has_presence(judge_point, touch_id) -> bool      # 在位查询（count > 0）
#   func press_ids(judge_point) -> Array[int]             # 该判定点上全部在位手指
#   func consume_press(judge_point, touch_id) -> bool     # 精确 -1；无则 false（禁止 max(0,) 兜底）
#   func touch_down(touch_id, judge_point)                # 采集链内部记账（arbiter 不调用）
#   func touch_up(touch_id)                               # 采集链内部记账，幂等（arbiter 不调用）
#
# ---- 所需 Note 目标接口（第二批给 note.gd 加）----
#   signal on_judged(result: Dictionary)   # 结果：note_id/judgment/type/timestamp/residual/press_id
#
# ---- ID 空间隔离（G10，第二批 DebugInput 对齐）----
#   真实触摸 0~9 / 鼠标 ≥1000（DebugInput.MOUSE_FINGER_ID 将改到本段）/ 虚拟手指独立段 ≥2000
# ============================================================================
class_name JudgmentArbiter
extends Node

signal note_judged(result: Dictionary)   # 观察信号（测试/调试用）；生产主链走 note.on_judged

# ---- 契约常量（v11 + #003，数值不可改）----
const TAP_PERFECT_MS := 80
const TAP_GOOD_MS := 160
const TOUCH_WINDOW_MS := 80
const HOLD_EARLY_RELEASE_MS := 40
const MISS_TIMEOUT_MS := 200

# ---- 判定键 ----
const JUDGMENT_PERFECT := "perfect"
const JUDGMENT_GOOD := "good"
const JUDGMENT_MISS := "miss"
const JUDGMENT_SUCCESS := "success"
const JUDGMENT_SPECIAL := "special"

# ---- ID 空间隔离 ----
const ID_SPACE_REAL_MIN := 0
const ID_SPACE_REAL_MAX := 9
const ID_SPACE_MOUSE_BASE := 1000
const ID_SPACE_VIRTUAL_BASE := 2000

# ---- 类型归一化（AC-13：谱面 type 全字符串键；覆盖 repo 六类型新旧兼容）----
const TYPE_ALIASES := {
	"translate": "TRANSLATE", "translation": "TRANSLATE", "move": "TRANSLATE", "trans": "TRANSLATE",
	"rotate": "ROTATE", "rotation": "ROTATE", "rot": "ROTATE", "spin": "ROTATE",
	"scale": "SCALE", "scaling": "SCALE", "scl": "SCALE",
	"touch": "TOUCH", "touches": "TOUCH",
	"hold": "HOLD", "holds": "HOLD", "long": "HOLD",
	"flick": "FLICK", "flk": "FLICK", "swipe": "FLICK",
}
# 顺序与 repo note.gd 的 NoteType 枚举一致（TRANSLATE,ROTATE,SCALE,TOUCH,HOLD,FLICK）
const CANONICAL_TYPES := ["TRANSLATE", "ROTATE", "SCALE", "TOUCH", "HOLD", "FLICK"]
const TAP_TYPES := ["TRANSLATE", "ROTATE", "SCALE", "FLICK"]

enum RecState { PENDING, ACTIVE, DONE, SPECIAL }

class RegistryEntry:
	var note_id: int = 0
	var judge_point: Object = null
	var note: Object = null
	var note_type: String = ""
	var hit_time: float = 0.0
	var duration: float = 1.0
	var required_hold_time: float = 0.0
	var state: int = RecState.PENDING
	var press_id: int = -1
	var pressed_at: float = -1.0

var _touch_source: Object = null
var _entries: Array = []
var _registry: Dictionary = {}      # {note: RegistryEntry}
var _next_note_id: int = 1          # note_id 自增（写入契约对照表）
var _pending: Array = []            # 待 flush 结果 [{note, payload}]
var _special_state: Dictionary = {} # {note: true} 运行时 special 标记（AC-9：非谱面字段）

# ---- 生命周期 ----
func _init(touch_source: Object = null):
	_touch_source = touch_source

func set_touch_source(source: Object) -> void:
	_touch_source = source

func get_touch_source() -> Object:
	return _touch_source

func register_judge_point(jp: Object) -> int:
	if jp == null or not "current_notes" in jp:
		return 0
	var count := 0
	for note in jp.current_notes:
		if note == null or _registry.has(note):
			continue  # 幂等注册
		var e := _make_entry(jp, note)
		_entries.append(e)
		_registry[note] = e
		count += 1
	return count

func unregister_judge_point(jp: Object) -> void:
	var keep: Array = []
	for e in _entries:
		if e.judge_point == jp:
			_registry.erase(e.note)
			_special_state.erase(e.note)
		else:
			keep.append(e)
	_entries = keep

func clear() -> void:
	_entries.clear()
	_registry.clear()
	_special_state.clear()
	_pending.clear()
	_next_note_id = 1

func teardown() -> void:
	clear()
	_touch_source = null

# ---- 查询钩子（测试/对账用）----
func registry_size() -> int:
	return _entries.size()

func pending_count() -> int:
	return _pending.size()

func note_id_of(note: Object) -> int:
	var e: RegistryEntry = _registry.get(note)
	return e.note_id if e != null else -1

func state_of(note: Object) -> int:
	var e: RegistryEntry = _registry.get(note)
	return e.state if e != null else -1

# ---- special 状态标记（AC-9：运行时置位；无副作用/可重入）----
func mark_special(note: Object) -> void:
	if note == null:
		return
	_special_state[note] = true
	var e: RegistryEntry = _registry.get(note)
	if e != null:
		e.state = RecState.SPECIAL

func unmark_special(note: Object) -> void:
	if note == null:
		return
	_special_state.erase(note)
	var e: RegistryEntry = _registry.get(note)
	if e != null and e.state == RecState.SPECIAL:
		e.state = RecState.PENDING

func is_special(note: Object) -> bool:
	return _special_state.has(note)

# ---- 类型归一化（AC-13 / G11）：谱面字符串键全走 TYPE_ALIASES，无数值落盘路径 ----
static func normalize_type(raw) -> String:
	if raw is String:
		var low: String = raw.to_lower()
		if TYPE_ALIASES.has(low):
			return TYPE_ALIASES[low]
		var upper: String = raw.to_upper()
		if upper in CANONICAL_TYPES:
			return upper
		return ""
	if raw is int:
		# 对象内枚举数值允许（note.note_type），仅用于恢复键名；
		# 非法/越界数值直接拒收（不依赖枚举数值落盘）。
		if raw >= 0 and raw < CANONICAL_TYPES.size():
			return CANONICAL_TYPES[raw]
		return ""
	return ""

# ---- 主循环（四步判定 + 延迟 flush）----
func tick(now: float) -> void:
	_step_timeout(now)
	_step_tap(now)
	_step_hold(now)
	_step_reconcile(now)
	flush()

# ---- 事件入口（第二批由 TouchManager 采集链转发；now 来自 ChartClock.now()）----
func on_touch_start(touch_id: int, pos: Vector2, now: float) -> void:
	var jp := _resolve_judge_point(pos)
	if jp == null:
		return
	_attempt_press(touch_id, jp, now)

func on_touch_end(touch_id: int, now: float) -> void:
	_on_release(touch_id, now)

# ---- 延迟 flush（红线1：先清空再 emit，回调时刻 pending 恒为 0）----
func flush() -> void:
	if _pending.is_empty():
		return
	var batch := _pending
	_pending = []  # 先清空再 emit（红线1试金石）
	for item in batch:
		var note: Object = item["note"]
		var payload: Dictionary = item["payload"]
		if note != null and note.has_signal("on_judged"):
			note.emit_signal("on_judged", payload)
		note_judged.emit(payload)

# ---- 内部：注册 ----
func _make_entry(jp: Object, note: Object) -> RegistryEntry:
	var e := RegistryEntry.new()
	e.note_id = _next_note_id
	_next_note_id += 1
	e.judge_point = jp
	e.note = note
	e.note_type = normalize_type(note.note_type) if "note_type" in note else ""
	e.hit_time = float(note.hit_time) if "hit_time" in note else 0.0
	e.duration = float(note.duration) if "duration" in note else 1.0
	e.required_hold_time = float(note.required_hold_time) if "required_hold_time" in note else 0.0
	return e

func _resolve_judge_point(pos: Vector2) -> Object:
	if _touch_source == null or not _touch_source.has_method("find_judgepoint_at_position"):
		return null
	return _touch_source.find_judgepoint_at_position(pos)

func _is_special(e: RegistryEntry) -> bool:
	return e.state == RecState.SPECIAL or _special_state.has(e.note)

func _is_undecidable(e: RegistryEntry) -> bool:
	return e.note_type == ""

# ---- 四步：1) 全扫描超时 ----
func _step_timeout(now: float) -> void:
	for e in _entries:
		if e.state == RecState.DONE or _is_special(e) or _is_undecidable(e):
			continue
		var deadline: float = e.hit_time + MISS_TIMEOUT_MS / 1000.0
		if e.note_type == "HOLD" and e.state == RecState.ACTIVE:
			deadline = e.hit_time + e.required_hold_time + MISS_TIMEOUT_MS / 1000.0
		if now >= deadline:
			_emit_result(e, JUDGMENT_MISS, now, _residual_of(e), e.press_id)

# ---- 四步：2) tap 判定（在位跨窗即判，判后 consume 一次按下）----
func _step_tap(now: float) -> void:
	for e in _entries:
		if e.state != RecState.PENDING or _is_special(e) or _is_undecidable(e):
			continue
		if not e.note_type in TAP_TYPES:
			continue
		var dt: float = now - e.hit_time
		if absf(dt) > TAP_GOOD_MS / 1000.0:
			continue
		var tid := _find_press_for_note(e)
		if tid < 0:
			continue
		var judgment := JUDGMENT_PERFECT if absf(dt) <= TAP_PERFECT_MS / 1000.0 else JUDGMENT_GOOD
		e.press_id = tid
		if _touch_source != null and _touch_source.has_method("consume_press"):
			_touch_source.consume_press(e.judge_point, tid)
		_emit_result(e, judgment, now, 0.0, tid)

# ---- 四步：3) hold 判定（按下启动 + 进度推进 + 完成）----
func _step_hold(now: float) -> void:
	for e in _entries:
		if e.note_type != "HOLD" or _is_special(e) or _is_undecidable(e):
			continue
		if e.state == RecState.DONE:
			continue
		if e.state == RecState.PENDING:
			# 启动窗口 [hit_time, hit_time + 200ms]，按住跨进窗口即可启动
			if now < e.hit_time or now > e.hit_time + MISS_TIMEOUT_MS / 1000.0:
				continue
			var tid := _find_press_for_note(e)
			if tid < 0:
				continue
			e.state = RecState.ACTIVE
			e.press_id = tid
			e.pressed_at = now
			continue
		# ACTIVE：推进进度
		var completed := false
		if e.note != null and e.note.has_method("update_hold_progress"):
			completed = e.note.update_hold_progress(now)
		if completed or now >= e.hit_time + e.required_hold_time:
			# 【v3.3.8 修复】先 emit 再置 DONE：_emit_result 内部置 DONE + 幂等屏障，
			# 若调用前就置 DONE 会被屏障直接 return → 结果被吞（hold 判了但无输出/不消失）
			_emit_result(e, JUDGMENT_SUCCESS, now, 0.0, e.press_id)

# ---- 四步：4) 对账（TOUCH 在位终态 AC-7 + 残余点随判定产出）----
func _step_reconcile(now: float) -> void:
	for e in _entries:
		if e.note_type != "TOUCH" or _is_special(e) or _is_undecidable(e):
			continue
		if e.state != RecState.PENDING:
			continue
		if now < e.hit_time or now > e.hit_time + TOUCH_WINDOW_MS / 1000.0:
			continue
		var tid := _find_press_for_note(e)
		if tid < 0:
			continue
		e.press_id = tid
		# TOUCH 在位终态：不 consume（按住一路吃 42/46/50 链路）
		_emit_result(e, JUDGMENT_PERFECT, now, 0.0, tid)

# ---- 手指查询：判定点上的在位手指（账本 count>0）----
func _find_press_for_note(e: RegistryEntry) -> int:
	if _touch_source == null or not _touch_source.has_method("press_ids"):
		return -1
	var ids: Array = _touch_source.press_ids(e.judge_point)
	if ids.is_empty():
		return -1
	return int(ids[0])

# ---- 按下处理：一次按下触发一次判定（hold 启动 / touch 在位 / tap 分级）----
func _attempt_press(touch_id: int, jp: Object, now: float) -> void:
	for e in _entries:
		if e.judge_point != jp or e.state != RecState.PENDING or _is_special(e) or _is_undecidable(e):
			continue
		if e.note_type == "HOLD":
			if now >= e.hit_time and now <= e.hit_time + MISS_TIMEOUT_MS / 1000.0:
				e.state = RecState.ACTIVE
				e.press_id = touch_id
				e.pressed_at = now
				return
			continue  # 启动窗口未到：继续看后面是否有可判音符
		if e.note_type == "TOUCH":
			if now >= e.hit_time and now <= e.hit_time + TOUCH_WINDOW_MS / 1000.0:
				e.press_id = touch_id
				_emit_result(e, JUDGMENT_PERFECT, now, 0.0, touch_id)
				return
			continue
		# tap 类
		var dt: float = now - e.hit_time
		if absf(dt) <= TAP_GOOD_MS / 1000.0:
			var judgment := JUDGMENT_PERFECT if absf(dt) <= TAP_PERFECT_MS / 1000.0 else JUDGMENT_GOOD
			e.press_id = touch_id
			if _touch_source != null and _touch_source.has_method("consume_press"):
				_touch_source.consume_press(e.judge_point, touch_id)
			_emit_result(e, judgment, now, 0.0, touch_id)
			return

# ---- 抬起处理：hold 提前 40ms 松手宽容 / 中途松手残余点 ----
func _on_release(touch_id: int, now: float) -> void:
	for e in _entries:
		if e.note_type != "HOLD" or _is_special(e) or _is_undecidable(e):
			continue
		if e.state != RecState.ACTIVE or e.press_id != touch_id:
			continue
		if e.note != null and e.note.has_method("update_hold_progress"):
			e.note.update_hold_progress(now)
		var complete_at: float = e.hit_time + e.required_hold_time
		if now >= complete_at - HOLD_EARLY_RELEASE_MS / 1000.0:
			# 【v3.3.8 修复】同 _step_hold：先 emit（内部置 DONE），勿先置 DONE 吞结果
			_emit_result(e, JUDGMENT_SUCCESS, now, 0.0, touch_id)
		else:
			var residual := _residual_of(e)
			_emit_result(e, JUDGMENT_MISS, now, residual, touch_id)

# ---- 残余点（P2：1 − 完成进度，对账阶段产出）----
func _residual_of(e: RegistryEntry) -> float:
	if e.note_type == "HOLD":
		var fill := 0.0
		if e.note != null and "current_fill" in e.note:
			fill = float(e.note.current_fill)
		return clampf(1.0 - fill, 0.0, 1.0)
	return 1.0

# ---- 结果入队（幂等屏障：state 置 DONE 后不再判）----
func _emit_result(e: RegistryEntry, judgment: String, now: float, residual: float, press_id: int) -> void:
	if e.state == RecState.DONE or e.state == RecState.SPECIAL:
		return  # 幂等
	e.state = RecState.DONE
	var payload := {
		"note_id": e.note_id,
		"judgment": judgment,
		"type": e.note_type,
		"timestamp": now,
		"residual": residual,
		"press_id": press_id,
	}
	_pending.append({"note": e.note, "payload": payload})

# ---- ID 空间隔离（G10）：真实触摸 0~9 / 鼠标 ≥1000 / 虚拟手指独立段 ≥2000 ----
static func id_space_of(touch_id: int) -> String:
	if touch_id >= ID_SPACE_VIRTUAL_BASE:
		return "virtual"
	if touch_id >= ID_SPACE_MOUSE_BASE:
		return "mouse"
	if touch_id >= ID_SPACE_REAL_MIN and touch_id <= ID_SPACE_REAL_MAX:
		return "real"
	return "unknown"
