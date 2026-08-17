# motion_base.gd
# #005 运动修饰层公共骨架（miyelai 架构审红线①：三骨架单点维护，非平行复制类）。
# RotationMotion（#004）/ ScaleMotion（#005）/ 未来 TranslateMotion 共用
# keyframes 构造/排序/线性插值逻辑，单点维护——改采样逻辑只改这一处。
# 铁律①：本类只做"采样计算"，不持有 Node、不写任何变换；
#         变换唯一写者是 Note.update_transform()。
class_name MotionBase
extends RefCounted

enum Mode { CONSTANT, KEYFRAMES }

var mode: int = Mode.CONSTANT

# keyframes 内部统一表示：[{"time": float(秒, 相对 hit_time, 判定前负), "value": float}, ...]，按 time 升序。
# 谱面字段（"deg"/"size"）由子类经 _load_keyframes(value_field) 映射到内部 "value"。
var _keyframes: Array[Dictionary] = []


# ===== 构造（子类调用）=====

## 载入 keyframes 并按 time 升序排序。value_field 由子类映射：
## rotation 传 "deg"（角度），scale 传 "size"（大小倍数）。
func _load_keyframes(frames: Array, value_field: String) -> void:
	mode = Mode.KEYFRAMES
	_keyframes.clear()
	for kf in frames:
		if typeof(kf) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = kf
		_keyframes.append({
			"time": float(d.get("time", 0.0)),
			"value": float(d.get(value_field, 0.0)),
		})
	_keyframes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["time"]) < float(b["time"]))


# ===== 采样 =====

## 实例采样：keyframes 线性插值 + 端点按首/末段斜率外推
## （#004 §4.6 定案：外推不突变、不闪烁——谱师在首/末帧外显式加帧即可覆盖）。
func _sample_keyframes(time_offset: float) -> float:
	return MotionBase.interp_keyframes(_keyframes, time_offset)


## 静态插值：AnchorValidator 与实例采样共用同一实现（单点维护）。
## frames 为内部表示 [{"time": float, "value": float}, ...]，按 time 升序。
## time_offset：距判定时刻的秒（0 = 判定时刻，判定前负、判定后正）。
static func interp_keyframes(frames: Array[Dictionary], time_offset: float) -> float:
	if frames.is_empty():
		return 0.0
	var first: Dictionary = frames[0]
	var last: Dictionary = frames[-1]
	if time_offset <= float(first["time"]):
		if frames.size() >= 2:
			var slope: float = (float(frames[1]["value"]) - float(first["value"])) / maxf(float(frames[1]["time"]) - float(first["time"]), 1e-9)
			return float(first["value"]) + slope * (time_offset - float(first["time"]))
		return float(first["value"])
	if time_offset >= float(last["time"]):
		if frames.size() >= 2:
			var slope: float = (float(last["value"]) - float(frames[-2]["value"])) / maxf(float(last["time"]) - float(frames[-2]["time"]), 1e-9)
			return float(last["value"]) + slope * (time_offset - float(last["time"]))
		return float(last["value"])
	for i in range(frames.size() - 1):
		var a: Dictionary = frames[i]
		var b: Dictionary = frames[i + 1]
		if time_offset >= float(a["time"]) and time_offset <= float(b["time"]):
			var k: float = (time_offset - float(a["time"])) / maxf(float(b["time"]) - float(a["time"]), 1e-9)
			return lerpf(float(a["value"]), float(b["value"]), k)
	return float(last["value"])


## 静态插值（Vector2 版）：TranslateMotion 采样与 AnchorValidator 校验共用（单点维护，与 float 版并列）。
## frames 为内部表示 [{"time": float, "value": Vector2}, ...]，按 time 升序。
## 语义与 interp_keyframes 完全同构（端点按首/末段斜率外推、帧间线性插值）。
## #006：translate 值域为 Vector2，float 版插值无法复用——此方法为唯一 Vector2 采样实现（红线①不平行复制）。
static func interp_keyframes_v2(frames: Array[Dictionary], time_offset: float) -> Vector2:
	if frames.is_empty():
		return Vector2.ZERO
	var first: Dictionary = frames[0]
	var last: Dictionary = frames[-1]
	if time_offset <= float(first["time"]):
		if frames.size() >= 2:
			var slope: Vector2 = ((frames[1]["value"] as Vector2) - (first["value"] as Vector2)) / maxf(float(frames[1]["time"]) - float(first["time"]), 1e-9)
			return (first["value"] as Vector2) + slope * (time_offset - float(first["time"]))
		return first["value"] as Vector2
	if time_offset >= float(last["time"]):
		if frames.size() >= 2:
			var slope: Vector2 = ((last["value"] as Vector2) - (frames[-2]["value"] as Vector2)) / maxf(float(last["time"]) - float(frames[-2]["time"]), 1e-9)
			return (last["value"] as Vector2) + slope * (time_offset - float(last["time"]))
		return last["value"] as Vector2
	for i in range(frames.size() - 1):
		var a: Dictionary = frames[i]
		var b: Dictionary = frames[i + 1]
		if time_offset >= float(a["time"]) and time_offset <= float(b["time"]):
			var k: float = (time_offset - float(a["time"])) / maxf(float(b["time"]) - float(a["time"]), 1e-9)
			return (a["value"] as Vector2).lerp(b["value"] as Vector2, k)
	return last["value"] as Vector2
