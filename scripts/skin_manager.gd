# skin_manager.gd (AutoLoad 单例)
# 功能：管理皮肤资源，提供贴图获取接口
extends Node

# ===== 变量定义 =====
var current_skin: SkinResource = null
var default_skin_path: String = "res://skins/default/skin.tres"

# 默认贴图颜色（当没有皮肤时使用）
var default_judge_point_color: Color = Color(0, 0.5, 1, 0.7)
var default_note_color: Color = Color(1, 0.5, 0, 0.9)


# ===== 生命周期 =====
func _ready():
	load_skin(default_skin_path)


# ===== 公共方法 =====
func load_skin(path: String) -> bool:
	if ResourceLoader.exists(path):
		current_skin = load(path)
		print("皮肤加载成功: ", path)
		return true
	else:
		print("皮肤不存在，使用默认占位: ", path)
		current_skin = null
		return false


func get_judge_point_texture() -> Texture2D:
	if current_skin and current_skin.judge_point_texture:
		return current_skin.judge_point_texture
	return _create_placeholder_texture(default_judge_point_color)


func get_note_texture(note_type: int) -> Texture2D:
	if current_skin:
		match note_type:
			Note.NoteType.TRANSLATE:
				if current_skin.note_translate_texture:
					return current_skin.note_translate_texture
			Note.NoteType.ROTATE:
				if current_skin.note_rotate_texture:
					return current_skin.note_rotate_texture
			Note.NoteType.SCALE:
				if current_skin.note_scale_texture:
					return current_skin.note_scale_texture
			Note.NoteType.TOUCH:
				# 【v3.2 更名】DRAG → TOUCH（旧枚举名已不存在；皮肤字段 note_drag_texture 保留兼容）
				if current_skin.note_drag_texture:
					return current_skin.note_drag_texture
			Note.NoteType.HOLD:
				if current_skin.note_hold_texture:
					return current_skin.note_hold_texture
	
	# 没有皮肤或指定贴图时，返回默认占位
	return _create_placeholder_texture(default_note_color)


func get_effect_texture(result: String) -> Texture2D:
	if not current_skin:
		return null
	
	match result:
		"perfect":
			return current_skin.perfect_effect
		"good":
			return current_skin.good_effect
		"miss":
			return current_skin.miss_effect
		_:
			return null


# ===== 私有方法 =====
func _create_placeholder_texture(color: Color) -> Texture2D:
	var image = Image.create(64, 64, false, Image.FORMAT_RGBA8)
	image.fill(color)
	
	# 添加边框效果（让占位符更明显）
	for x in range(64):
		image.set_pixel(x, 0, Color.WHITE)
		image.set_pixel(x, 63, Color.WHITE)
		image.set_pixel(0, x, Color.WHITE)
		image.set_pixel(63, x, Color.WHITE)
	
	var texture = ImageTexture.create_from_image(image)
	return texture
