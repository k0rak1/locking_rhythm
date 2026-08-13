# skin_resource.gd
# 皮肤资源文件，存储所有贴图路径
extends Resource
class_name SkinResource

# ===== 判定点贴图 =====
@export var judge_point_texture: Texture2D

# ===== 音符贴图（按类型）=====
@export var note_translate_texture: Texture2D
@export var note_rotate_texture: Texture2D
@export var note_scale_texture: Texture2D
@export var note_drag_texture: Texture2D
@export var note_hold_texture: Texture2D

# ===== 判定效果贴图（可选）=====
@export var perfect_effect: Texture2D
@export var good_effect: Texture2D
@export var miss_effect: Texture2D
