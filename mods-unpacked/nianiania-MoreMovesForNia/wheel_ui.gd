extends CanvasLayer
## The wheel itself: dim veil, disc, labels and the hover highlight.
## It knows nothing about moves, states or animations -- it only draws `labels`
## and reports which slice the cursor is over.

const VEIL_COLOR := Color(0.58, 0.58, 0.62, 1.0)
const RING_COLOR := Color(0.86, 0.86, 0.88, 0.75)
const BG_COLOR := Color(0.02, 0.02, 0.02, 0.62)
const DIV_COLOR := Color(0.55, 0.55, 0.58, 0.45)
const TEXT_COLOR := Color(0.90, 0.90, 0.92, 1.0)
const TEXT_HOT := Color(1.0, 1.0, 1.0, 1.0)

var labels: Array = []
var hover := -1
## Demo mode drives the highlight itself, so polling the mouse would fight it.
var demo := false

var _veil: ColorRect = null
var _disc: Control = null
var _open_ms := 0
var _time := 0.0


func _ready() -> void:
	layer = 128

	_veil = ColorRect.new()
	_veil.color = VEIL_COLOR
	_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# multiply, not alpha-over: the scene keeps its colour and only gets darker, so
	# the veil never turns into a grey wash sitting on top of the picture
	var mul := CanvasItemMaterial.new()
	mul.blend_mode = CanvasItemMaterial.BLEND_MODE_MUL
	_veil.material = mul
	_veil.modulate.a = 1.0
	add_child(_veil)

	_disc = Control.new()
	_disc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_disc.draw.connect(_draw)
	add_child(_disc)


func open() -> void:
	_open_ms = Time.get_ticks_msec()
	hover = -1
	_veil.color = Color.WHITE
	visible = true


func close() -> void:
	visible = false


func veil_blend_mode() -> int:
	if _veil == null or _veil.material == null:
		return -1
	return int((_veil.material as CanvasItemMaterial).blend_mode)


func is_open() -> bool:
	return visible


func slot_count() -> int:
	return labels.size() + 1


func label_of(slot: int) -> String:
	if slot >= labels.size():
		return "CLOSE"
	return String(labels[slot])


func _process(delta: float) -> void:
	_time += delta
	if not demo:
		hover = slot_at_pointer()
	# multiply has no useful alpha, so the fade is a lerp from white (identity)
	_veil.color = Color.WHITE.lerp(VEIL_COLOR, _pop())
	_disc.queue_redraw()


## Slices start at the top and run clockwise; index labels.size() is CLOSE.
func slot_at_pointer() -> int:
	var d := _disc.get_local_mouse_position() - _center()
	if d.length() < _radius() * 0.35:
		return -1
	var ang := atan2(d.y, d.x) + PI * 0.5
	if ang < 0.0:
		ang += TAU
	return int(ang / TAU * float(slot_count())) % slot_count()


# ------------------------------------------------------------------ geometry
## stretch mode is "viewport", so drawing space is always 640x480 -- using the
## window size would push the wheel off canvas in fullscreen.
func _viewport_size() -> Vector2:
	return _disc.get_viewport_rect().size


func _center() -> Vector2:
	return _viewport_size() * 0.5


func _radius() -> float:
	return min(_viewport_size().x, _viewport_size().y) * 0.30 + slot_count() * 2.0


func _slot_angle(slot: int) -> float:
	return TAU * (float(slot) + 0.5) / float(slot_count()) - PI * 0.5


func _pop() -> float:
	var age := float(Time.get_ticks_msec() - _open_ms) / 165.0
	return clamp(1.0 - pow(1.0 - age, 3.0), 0.0, 1.0)


func _fade(c: Color, k: float) -> Color:
	return Color(c.r, c.g, c.b, c.a * k)


## Outline of one slice between two radii, used to fill the hovered slice.
func _slice_points(a0: float, a1: float, r_in: float, r_out: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var steps := 14
	var c := _center()
	for i in steps + 1:
		pts.append(c + Vector2.from_angle(lerp(a0, a1, float(i) / float(steps))) * r_out)
	for i in steps + 1:
		pts.append(c + Vector2.from_angle(lerp(a1, a0, float(i) / float(steps))) * r_in)
	return pts


func _draw() -> void:
	var c := _center()
	var breath := 1.0 + 0.012 * sin(_time * 2.2)
	var r := _radius() * (0.82 + 0.18 * _pop()) * breath
	var n := slot_count()

	_disc.draw_circle(c, r, _fade(BG_COLOR, _pop()))
	_disc.draw_arc(c, r, 0.0, TAU, 96, _fade(RING_COLOR, _pop()), 2.0, true)
	_disc.draw_arc(c, r * 0.42, 0.0, TAU, 64, _fade(DIV_COLOR, _pop()), 1.0, true)

	for i in n:
		var a0 := _slot_angle(i) - PI / float(n)
		var a1 := a0 + TAU / float(n)
		var hot := i == hover
		if hot:
			# fill the whole slice instead of drawing a band along the rim: a band
			# reads as "shifted" because the ring is thinner than the highlight
			_disc.draw_colored_polygon(
				_slice_points(a0, a1, r * 0.42, r * 0.97),
				_fade(Color(0.92, 0.92, 0.95, 0.15 * breath), _pop()))
		# separator goes on the slice BORDER, the label in the middle of the slice
		var edge := Vector2.from_angle(a0)
		_disc.draw_line(c + edge * r * 0.42, c + edge * r, _fade(DIV_COLOR, _pop()), 1.0)
		var dir := Vector2.from_angle(_slot_angle(i))
		var label := label_of(i)
		var font := ThemeDB.fallback_font
		var size := 15 if hot else 14
		var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		# a slow per-label wobble, each slice on its own phase: the wheel feels
		# hand-held instead of printed, without anything actually moving around
		var wob := Vector2(
			0.45 * sin(_time * 1.7 + float(i) * 2.1),
			0.65 * sin(_time * 2.3 + float(i) * 1.3))
		var pos := c + dir * r * (0.75 if hot else 0.72) + wob - Vector2(w * 0.5, -size * 0.35)
		_disc.draw_string(font, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, size,
			_fade(TEXT_HOT if hot else TEXT_COLOR, _pop()))
