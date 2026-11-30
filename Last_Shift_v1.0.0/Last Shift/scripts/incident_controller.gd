@tool
class_name IncidentController
extends RefCounted
## Поломки в бункере: маркеры-«горячие точки» над местом аварии (течь, замыкание, заклинившая дверь).
## Маркеры кликабельны: E открывает окно ремонта. В редакторе Godot не создаются.

const M := preload("res://scripts/models.gd")
var host: BunkerWorld
var markers: Array = []  # {"id", "node"}

# места аварий (течь, замыкание) — на стенах бункера, не посреди комнат.
# pos.y — высота над полом (FLOOR), stand — точка (x, z), куда встаёт игрок.
# Места свободны от мебели у стены; индекс хранится в сохранении (spot), поэтому порядок и число (6) менять нельзя.
const SPOTS := [
	{"pos": Vector3(-13.55, 1.5, -5.8), "stand": Vector2(-12.1, -5.8)},   # западная стена, у лестницы
	{"pos": Vector3(-13.55, 1.5, 11.5), "stand": Vector2(-12.1, 11.5)},   # западная стена, у грядок
	{"pos": Vector3(8.8, 1.5, -7.6), "stand": Vector2(8.8, -6.0)},        # северная стена, у кухни
	{"pos": Vector3(-3.0, 1.5, 15.3), "stand": Vector2(-3.0, 13.8)},      # южная стена, между грядкой и печью
	{"pos": Vector3(6.0, 1.5, 15.3), "stand": Vector2(6.0, 13.8)},        # южная стена, у измельчителя
	{"pos": Vector3(-3.5, 1.5, 8.7), "stand": Vector2(-3.5, 10.2)},       # внутренняя стена гаража (южная сторона)
	# запасные места (индексы 0–5 выше не менять — они хранятся в сохранениях): игра выбирает только те, что не закрыты мебелью
	{"pos": Vector3(-13.55, 1.5, 14.3), "stand": Vector2(-12.1, 14.3)},   # западная стена, юго-запад
	{"pos": Vector3(-13.55, 1.5, 0.2), "stand": Vector2(-12.1, 0.2)},     # западная стена, между воротами
	{"pos": Vector3(-9.0, 1.5, 15.3), "stand": Vector2(-9.0, 13.9)},      # южная стена, за грядкой
	{"pos": Vector3(-11.5, 1.5, 8.7), "stand": Vector2(-11.5, 10.2)},     # стена гаража, западный кусок
	{"pos": Vector3(-1.0, 1.5, 8.7), "stand": Vector2(-1.0, 10.2)},       # стена гаража, у проёма
	{"pos": Vector3(-4.0, 1.5, 7.3), "stand": Vector2(-4.0, 5.8)},        # стена гаража, северная сторона
	{"pos": Vector3(-3.05, 1.5, -4.0), "stand": Vector2(-4.5, -4.0)},     # внутренняя стена у лестницы
]
# заклинившая дверь — всегда на самих воротах бункера (изнутри, рядом с проёмом)
const DOOR_SPOT := {"pos": Vector3(-13.6, 1.35, -2.75), "stand": Vector2(-12.3, -2.75)}


# Место поломки (для маркера и для сотрудника, который идёт чинить): pos, stand
static func spot_data(inc: Dictionary) -> Dictionary:
	if String(inc.kind) == "door":
		return DOOR_SPOT
	return SPOTS[clampi(int(inc.spot), 0, SPOTS.size() - 1)]

func _init(h: BunkerWorld) -> void:
	host = h


# Что закрывает стену: станции (построены они или нет — место за ними всё равно закрыто),
# постройки-реквизит, мебель и предметы со своей зоной коллизии. Сами стены не считаются.
func _blockers() -> Array:
	var out: Array = []
	for d in StationController.STATIONS:
		var p: Vector3 = d.pos
		var s: Vector3 = d.size
		out.append(Rect2(p.x - s.x / 2.0, p.z - s.z / 2.0, s.x, s.z))
	for k in host.builder.props:
		var n: Node3D = host.builder.props[k]
		if is_instance_valid(n) and n.is_inside_tree():
			out.append(Rect2(n.global_position.x - 0.8, n.global_position.z - 0.8, 1.6, 1.6))
	for it in host.layout.editor_items:
		var ob: Vector3 = it.obs
		if ob.x <= 0.0:
			continue
		var mvn: Node3D = it.mv
		if not is_instance_valid(mvn) or not mvn.is_inside_tree():
			continue
		if minf(ob.x, ob.y) <= 1.3 and maxf(ob.x, ob.y) >= 3.0 and not bool(it.get("pickable", false)):
			continue  # длинная тонкая зона без «кликабельности» — это стена
		var off: Vector2 = it.get("obs_off", Vector2.ZERO)
		var tf := mvn.global_transform
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for kx in [-0.5, 0.5]:
			for kz in [-0.5, 0.5]:
				var q: Vector3 = tf * Vector3(off.x + ob.x * kx, 0.0, off.y + ob.y * kz)
				lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.z))
				hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.z))
		out.append(Rect2(lo, hi - lo))
	return out


# Места, где поломка не окажется за объектом: маркер не ближе 0,9 м к мебели, а место, где встанет герой, не занято
func valid_spots() -> Array:
	var bl := _blockers()
	var ok: Array = []
	for i in SPOTS.size():
		var sp: Dictionary = SPOTS[i]
		var pos: Vector3 = sp.pos
		var st: Vector2 = sp.stand
		var good := true
		for r in bl:
			if (r as Rect2).grow(0.9).has_point(Vector2(pos.x, pos.z)) or (r as Rect2).grow(0.2).has_point(st):
				good = false
				break
		if good:
			ok.append(i)
	if ok.is_empty():
		for i in SPOTS.size():
			ok.append(i)
	return ok


func sync() -> void:
	if Engine.is_editor_hint():
		return
	Game.inc_valid_spots = valid_spots()
	# убрать маркеры исчезнувших аварий: сразу вычищаем из interactables,
	# иначе клик по queue_free-узлу роняет движок до конца кадра
	var alive: Array = []
	for m in markers:
		var found := false
		for inc in Game.incidents:
			if inc.id == m.id:
				found = true
				break
		if found:
			alive.append(m)
		elif is_instance_valid(m.node):
			host.interactables.erase(m.node)
			m.node.queue_free()
	markers = alive
	for inc in Game.incidents:
		if _marker(int(inc.id)) != null:
			continue
		_spawn_marker(inc)


func clear_markers() -> void:
	for m in markers:
		if is_instance_valid(m.node):
			host.interactables.erase(m.node)
			m.node.queue_free()
	markers.clear()


func _marker(id: int) -> Node3D:
	for m in markers:
		if m.id == id and is_instance_valid(m.node):
			return m.node
	return null


func _spawn_marker(inc: Dictionary) -> void:
	var spot: Dictionary = DOOR_SPOT if inc.kind == "door" else SPOTS[clampi(int(inc.spot), 0, SPOTS.size() - 1)]
	var body := Node3D.new()
	body.position = Vector3(spot.pos.x, WorldConfig.FLOOR + float(spot.pos.y), spot.pos.z)
	var col := Color(0.4, 0.6, 0.95) if inc.kind == "leak" else (Color(0.95, 0.62, 0.15) if inc.kind == "wire" else Color(0.85, 0.25, 0.2))
	# пульсирующий светящийся маркер покрупнее + цветной свет вокруг
	var pulse := Node3D.new()
	pulse.position = Vector3(0, 0.35, 0)
	body.add_child(pulse)
	M.box(pulse, Vector3(0.7, 0.7, 0.7), Vector3.ZERO, col, true)
	var glow := OmniLight3D.new()
	glow.light_color = col
	glow.light_energy = 2.6
	glow.omni_range = 4.5
	glow.position = Vector3(0, 0.5, 0.3)
	body.add_child(glow)
	var l := Label3D.new()
	l.text = Game.INC_KINDS[inc.kind].to_upper() + "!"
	l.font_size = 64
	l.pixel_size = 0.012
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.outline_size = 18
	l.modulate = col.lightened(0.25)
	l.position = Vector3(0, 1.35, 0)
	body.add_child(l)
	body.set_meta("label", l)
	body.set_meta("act", "inc:%d" % int(inc.id))
	body.set_meta("hint", "%s: нажмите E, чтобы открыть окно ремонта." % Game.INC_KINDS[inc.kind])
	var st: Vector2 = spot.stand
	body.set_meta("stand", Vector3(st.x, WorldConfig.H, st.y))
	body.set_meta("size", Vector3(1.0, 1.5, 1.0))
	_fx(body, String(inc.kind))
	host.add_child(body)
	host.interactables.append(body)
	markers.append({"id": inc.id, "node": body})
	# пульсация маркера и света: бросается в глаза, но тween умирает вместе с узлом
	var tw := host.create_tween().bind_node(body).set_loops()
	tw.set_parallel(true)
	tw.tween_property(pulse, "scale", Vector3(1.3, 1.3, 1.3), 0.45).set_trans(Tween.TRANS_SINE)
	tw.tween_property(glow, "light_energy", 4.2, 0.45).set_trans(Tween.TRANS_SINE)
	tw.chain().tween_property(pulse, "scale", Vector3.ONE, 0.45).set_trans(Tween.TRANS_SINE)
	tw.parallel().tween_property(glow, "light_energy", 1.8, 0.45).set_trans(Tween.TRANS_SINE)


func _fx(body: Node3D, kind: String) -> void:
	var pm := ParticleProcessMaterial.new()
	if kind == "leak":
		pm.direction = Vector3(0, -1, 0)
		pm.gravity = Vector3(0, -6.0, 0)
		pm.initial_velocity_min = 0.4
		pm.initial_velocity_max = 0.9
		pm.color = Color(0.45, 0.65, 0.9)
	elif kind == "wire":
		pm.direction = Vector3(0, 1, 0)
		pm.spread = 65.0
		pm.gravity = Vector3(0, -2.0, 0)
		pm.initial_velocity_min = 1.2
		pm.initial_velocity_max = 2.6
		pm.color = Color(1.0, 0.8, 0.3)
	else:
		pm.direction = Vector3(0, 1, 0)
		pm.spread = 40.0
		pm.gravity = Vector3(0, -0.5, 0)
		pm.initial_velocity_min = 0.5
		pm.initial_velocity_max = 1.0
		pm.color = Color(0.62, 0.62, 0.62)
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.15, 0.15)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(1, 1, 1, 0.75)
	mesh.material = m
	var pr := GPUParticles3D.new()
	pr.process_material = pm
	pr.draw_pass_1 = mesh
	pr.amount = 30
	pr.lifetime = 1.4
	pr.position = Vector3(0, 0.4, 0)
	pr.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pr.emitting = true
	body.add_child(pr)
