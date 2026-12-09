class_name ArrangementView
extends VBoxContainer
## Home screen = the song as tracks over a time ruler, with a mixer on every row:
## play-alone, mute, solo, volume and pan. Songs are as long as you make them (up
## to 10 minutes): there are no bars to set. Export bounces the mix to MP3/WAV.

signal open_track(track: Track)
signal export_requested
signal loop_builder_requested   # the "Loop" answer of the + chooser
signal add_instrument_requested
signal add_voice_requested
signal import_audio_requested   # the "Import" answer of the + chooser: a wav / mp3 / ogg file on a new track
signal home_requested

const HEAD_W := 240.0
const ROW_H := 56.0
const RULER_H := 32.0
const ZB := 30.0  # width of the zoom / menu buttons at the ends of the ruler
const MENU_NEW := 1
const MENU_TITLE := 2
const MENU_RENAME := 3
const MENU_DUP := 4
const MENU_EXPORT := 6
const MENU_HOME := 7

var _bar: HBoxContainer
var _undo_btn: IconButton
var _redo_btn: IconButton
var _project_menu: MenuButton
var _name_dialog: ConfirmationDialog
var _name_edit: LineEdit
var _play_btn: IconButton
var _bpm_label: Label
var _ruler: TimelineRuler
var _ruler_scroll: ScrollContainer  # follows _hscroll, so the header row never scrolls away

var _vscroll: ScrollContainer
var _heads: VBoxContainer
var _hscroll: ScrollContainer
var _lanes: VBoxContainer
var _empty: Label
var _lane_nodes: Array[TrackLane] = []
var _play_btns := {}  # Track -> IconButton
var _mix_popup: TrackMixPopup
var _add_popup: AddChoicePopup
var _delete_dialog: ConfirmationDialog
var _menu_track: Track


func _init() -> void:
	add_theme_constant_override("separation", 6)
	# ONE header row: [undo redo play tempo] [zoom -] [time ruler] [zoom +] [menu]
	# so the controls and the timeline share a line, and it stays put while the tracks scroll.
	_bar = HBoxContainer.new()
	_bar.add_theme_constant_override("separation", 8)
	add_child(_bar)
	_build_bar()
	_build_timeline()
	_build_popups()


func _ready() -> void:
	TrackManager.tracks_changed.connect(_rebuild_rows)
	TrackManager.length_changed.connect(_relayout_lanes)
	TrackManager.only_changed.connect(_refresh_play_icons)
	ProjectManager.state_changed.connect(_on_project_state)
	ProjectManager.project_list_changed.connect(_rebuild_project_menu)
	Transport.started.connect(_refresh_play_icons)
	Transport.stopped.connect(_refresh_play_icons)
	Transport.bpm_changed.connect(_update_labels)
	_hscroll.resized.connect(_relayout_lanes)
	_hscroll.get_h_scroll_bar().value_changed.connect(func(v: float): _ruler_scroll.scroll_horizontal = int(v))
	_rebuild_project_menu()
	_on_project_state()
	_rebuild_rows()


func _process(_d: float) -> void:
	if not is_visible_in_tree():
		return
	_update_labels()
	if _ruler_scroll.scroll_horizontal != _hscroll.scroll_horizontal:
		_ruler_scroll.scroll_horizontal = _hscroll.scroll_horizontal
	if Transport.playing and Transport.step >= 0:  # keep the playhead in view
		var x := (Transport.step + 0.5) * TrackLane.px_per_step
		var left := _hscroll.scroll_horizontal
		var right := left + _hscroll.size.x
		if x > right - 60.0 or x < left:
			_hscroll.scroll_horizontal = int(maxf(x - 80.0, 0.0))


# ------------------------------------------------------------- header
func _build_bar() -> void:
	var bar := _bar
	# the menu is the first thing in the header
	_project_menu = MenuButton.new()
	_project_menu.tooltip_text = "Menu: export, projects, rename... (your work saves itself)"
	_project_menu.focus_mode = Control.FOCUS_NONE
	_project_menu.custom_minimum_size = Vector2(ZB, 30)
	_project_menu.add_child(IconGlyph.new("menu"))
	_project_menu.get_popup().id_pressed.connect(_on_project_menu)
	_project_menu.get_popup().about_to_popup.connect(_rebuild_project_menu)  # fresh title every time it opens
	bar.add_child(_project_menu)

	# above the track names: undo, redo, play, tempo. Sized so the ruler starts exactly
	# where the lanes below start, and both run to the right edge of the screen.
	var corner := HBoxContainer.new()
	corner.custom_minimum_size = Vector2(HEAD_W - ZB - 16.0, RULER_H)
	corner.add_theme_constant_override("separation", 3)
	bar.add_child(corner)
	_undo_btn = IconButton.create("undo", "Undo", Vector2(24, 26))
	_undo_btn.pressed.connect(ProjectManager.undo)
	corner.add_child(_undo_btn)
	_redo_btn = IconButton.create("redo", "Redo", Vector2(24, 26))
	_redo_btn.pressed.connect(ProjectManager.redo)
	corner.add_child(_redo_btn)
	corner.add_child(_gap(4))
	_play_btn = IconButton.create("play", "Play (tap the time ruler to play from there)", Vector2(28, 26))
	_play_btn.glyph.glyph_color = Color.WHITE
	StudioTheme.tint_button(_play_btn, Color("2ed3b7").darkened(0.45))
	_play_btn.pressed.connect(_on_play)
	corner.add_child(_play_btn)
	# tempo: [-] 100 BPM [+] right in the header, no popup
	var tempo := HBoxContainer.new()
	tempo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tempo.add_theme_constant_override("separation", 2)
	corner.add_child(tempo)
	var slower := IconButton.create("minus", "Slower: 5 BPM less", Vector2(22, 26))
	slower.pressed.connect(func(): Transport.bpm -= 5.0)
	tempo.add_child(slower)
	var bpm_box := PanelContainer.new()
	bpm_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bpm_box.custom_minimum_size = Vector2(0, 26)
	bpm_box.tooltip_text = "Tempo (beats per minute)"
	var bpm_style := StudioTheme.box(Color("151920"), 4, 1, Color("2c3443"), 4)
	bpm_style.content_margin_top = 0
	bpm_style.content_margin_bottom = 0
	bpm_box.add_theme_stylebox_override("panel", bpm_style)
	tempo.add_child(bpm_box)
	_bpm_label = Label.new()
	_bpm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bpm_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_bpm_label.add_theme_font_size_override("font_size", 11)
	_bpm_label.mouse_filter = Control.MOUSE_FILTER_PASS  # lets the tooltip show
	bpm_box.add_child(_bpm_label)
	var faster := IconButton.create("plus", "Faster: 5 BPM more", Vector2(22, 26))
	faster.pressed.connect(func(): Transport.bpm += 5.0)
	tempo.add_child(faster)
	# add track: the + sits in the header, on the same row as play and tempo
	var add := IconButton.create("plus", "Add track: an instrument, a drum loop or your voice", Vector2(28, 26))
	add.glyph.glyph_color = Color.WHITE
	StudioTheme.tint_button(add, StudioTheme.ACCENT.darkened(0.25))
	add.pressed.connect(func(): _add_popup.popup_centered())
	corner.add_child(add)

	# the time ruler runs to the screen edge, in line with the tracks (zoom: Ctrl + scroll)
	# the header already spans the track-head width (menu + corner + gaps); the lanes start one
	# gap further right, so this gutter is only that gap: 0:00 on the ruler sits over the lanes' start
	var ruler_box := HBoxContainer.new()
	ruler_box.add_theme_constant_override("separation", 0)
	ruler_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ruler_box.custom_minimum_size = Vector2(0, RULER_H)
	bar.add_child(ruler_box)
	var gutter := Control.new()
	gutter.custom_minimum_size = Vector2(8.0, 0)
	ruler_box.add_child(gutter)
	_ruler_scroll = ScrollContainer.new()
	_ruler_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ruler_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_ruler_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_ruler_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	ruler_box.add_child(_ruler_scroll)
	_ruler = TimelineRuler.new()
	_ruler.play_from_requested.connect(_on_ruler_play)
	_ruler_scroll.add_child(_ruler)

	AudioEngine.set_master_volume(0.9)

	_name_dialog = ConfirmationDialog.new()
	_name_dialog.title = "Project name"
	_name_edit = LineEdit.new()
	_name_edit.custom_minimum_size = Vector2(240, 0)
	_name_dialog.add_child(_name_edit)
	_name_dialog.confirmed.connect(func(): ProjectManager.rename(_name_edit.text))
	add_child(_name_dialog)


## Scrolling on the arrangement: wheel = up/down, Shift + wheel = left/right, Ctrl + wheel = zoom,
## trackpad two-finger swipe = both ways, touch two-finger drag = both ways.
## Handled before the controls see it, so the tracks and the ruler scroll together.
const WHEEL_STEP := 60.0
var _touch := {}  # touch index -> position, for the two-finger drag


func _input(e: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if e is InputEventMouseButton and e.pressed and get_global_rect().has_point(get_global_mouse_position()):
		var button: int = e.button_index
		var up: bool = button == MOUSE_BUTTON_WHEEL_UP
		var down: bool = button == MOUSE_BUTTON_WHEEL_DOWN
		var left: bool = button == MOUSE_BUTTON_WHEEL_LEFT
		var right: bool = button == MOUSE_BUTTON_WHEEL_RIGHT
		if not (up or down or left or right):
			return
		if e.ctrl_pressed and (up or down):
			_zoom(1.5 if up else 1.0 / 1.5)
		elif e.shift_pressed or left or right:
			_scroll_by(_hscroll, true, WHEEL_STEP * (-1.0 if (up or left) else 1.0))
		else:
			_scroll_by(_vscroll, false, WHEEL_STEP * (-1.0 if up else 1.0))
		get_viewport().set_input_as_handled()
	elif e is InputEventPanGesture and get_global_rect().has_point(get_global_mouse_position()):
		_scroll_by(_hscroll, true, e.delta.x * 12.0)
		_scroll_by(_vscroll, false, e.delta.y * 12.0)
		get_viewport().set_input_as_handled()
	elif e is InputEventScreenTouch:
		if e.pressed and get_global_rect().has_point(e.position):
			_touch[e.index] = e.position
			if _touch.size() == 2:
				_pinch_base = _touch_spread()
		else:
			_touch.erase(e.index)
	elif e is InputEventScreenDrag and _touch.has(e.index) and _touch.size() >= 2:
		var before: Vector2 = _touch_mid()
		var spread_before := _touch_spread()
		_touch[e.index] = e.position
		var move: Vector2 = _touch_mid() - before
		var spread_change := _touch_spread() - spread_before
		if absf(spread_change) > 4.0 and absf(spread_change) > move.length():
			# two fingers pinching = ctrl + scroll: zoom the timeline, don't scroll
			var now := _touch_spread()
			if now > _pinch_base * 1.2:
				_pinch_base = now
				_zoom(1.5)
			elif now < _pinch_base / 1.2:
				_pinch_base = now
				_zoom(1.0 / 1.5)
		else:
			_scroll_by(_hscroll, true, -move.x)
			_scroll_by(_vscroll, false, -move.y)
		get_viewport().set_input_as_handled()


## Distance between the two fingers on the timeline (pinch).
func _touch_spread() -> float:
	var pts := _touch.values()
	if pts.size() < 2:
		return 0.0
	return (pts[0] as Vector2).distance_to(pts[1] as Vector2)


var _pinch_base := 0.0  # finger spread at the last zoom step


func _touch_mid() -> Vector2:
	var sum := Vector2.ZERO
	for p in _touch.values():
		sum += p
	return sum / float(_touch.size())


## Move a scroll box by `d` pixels, staying inside its range. Tiny moves still move one pixel.
func _scroll_by(sc: ScrollContainer, horizontal: bool, d: float) -> void:
	if d == 0.0:
		return
	var step := int(roundf(d))
	if step == 0:
		step = 1 if d > 0.0 else -1
	var bar: ScrollBar = sc.get_h_scroll_bar() if horizontal else sc.get_v_scroll_bar()
	var top := int(maxf(bar.max_value - bar.page, 0.0))
	if horizontal:
		sc.scroll_horizontal = clampi(sc.scroll_horizontal + step, 0, top)
	else:
		sc.scroll_vertical = clampi(sc.scroll_vertical + step, 0, top)


func _gap(w: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(w, 0)
	return c

func _rebuild_project_menu() -> void:
	var pop := _project_menu.get_popup()
	pop.clear()
	pop.add_item(ProjectManager.project_name, MENU_TITLE)
	pop.set_item_disabled(0, true)
	pop.add_separator()
	pop.add_item("Export song (MP3 / WAV)...", MENU_EXPORT)
	pop.add_item("All projects", MENU_HOME)
	pop.add_separator()
	pop.add_item("New project", MENU_NEW)
	pop.add_item("Rename...", MENU_RENAME)
	pop.add_item("Duplicate", MENU_DUP)


func _on_project_menu(id: int) -> void:
	match id:
		MENU_EXPORT:
			export_requested.emit()
		MENU_HOME:
			home_requested.emit()
		MENU_NEW:
			Transport.stop()
			ProjectManager.new_project()
		MENU_RENAME:
			_name_edit.text = ProjectManager.project_name
			_name_dialog.popup_centered()
		MENU_DUP:
			ProjectManager.duplicate_project()


func _on_project_state() -> void:
	_undo_btn.disabled = not ProjectManager.can_undo()
	_redo_btn.disabled = not ProjectManager.can_redo()


# ---------------------------------------------------------- transport
func _zoom(factor: float) -> void:
	TrackLane.px_per_step = clampf(TrackLane.px_per_step * factor, 0.6, 18.0)
	_relayout_lanes()


func _update_labels() -> void:
	var bpm_text := "%d" % int(Transport.bpm)
	if _bpm_label.text != bpm_text:
		_bpm_label.text = bpm_text


## Tap on the time ruler: play from that point (while playing, jump there).
func _on_ruler_play(step: int) -> void:
	TrackManager.set_start_step(step)
	if Transport.playing or not TrackManager.has_audible_content():
		return
	_on_play()


func _on_play() -> void:
	if Transport.playing:
		Transport.stop()
		return
	if not TrackManager.has_audible_content():
		return
	_play_btn.disabled = true
	await TrackManager.play_all()
	_play_btn.disabled = false


func _refresh_play_icons() -> void:
	_play_btn.icon_name = "stop" if (Transport.playing and TrackManager.only == null) else "play"
	for t in _play_btns:
		var b: IconButton = _play_btns[t]
		b.icon_name = "stop" if (Transport.playing and TrackManager.only == t) else "play"


# ----------------------------------------------------------- timeline
func _build_timeline() -> void:
	_vscroll = ScrollContainer.new()
	_vscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_vscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_vscroll)
	var box := HBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	_vscroll.add_child(box)

	_heads = VBoxContainer.new()
	_heads.custom_minimum_size = Vector2(HEAD_W, 0)
	_heads.add_theme_constant_override("separation", 8)
	box.add_child(_heads)

	_hscroll = ScrollContainer.new()
	_hscroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_hscroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(_hscroll)
	_lanes = VBoxContainer.new()
	_lanes.add_theme_constant_override("separation", 8)
	_hscroll.add_child(_lanes)

	_empty = Label.new()
	_empty.text = "Your song is empty.\n\nTap  +  at the top to add a track,  choose an instrument,\nthen hum a melody or play the keys."
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.add_theme_color_override("font_color", StudioTheme.DIM)
	_empty.custom_minimum_size = Vector2(0, 150)
	_empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty.add_theme_font_size_override("font_size", 14)
	_vscroll.resized.connect(_relayout_lanes)


func _rebuild_rows() -> void:
	for c in _heads.get_children():
		_heads.remove_child(c)
		c.queue_free()
	for c in _lanes.get_children():
		_lanes.remove_child(c)
		if c != _empty:
			c.queue_free()
	_lane_nodes.clear()
	_play_btns.clear()

	if TrackManager.tracks.is_empty():
		_lanes.add_child(_empty)
	for t in TrackManager.tracks:
		_heads.add_child(_make_head(t))
		var lane := TrackLane.new()
		lane.track = t
		lane.custom_minimum_size = Vector2(0, ROW_H)
		lane.tapped.connect(func(): open_track.emit(t))
		_lanes.add_child(lane)
		_lane_nodes.append(lane)

	_relayout_lanes()
	_refresh_play_icons()
	_update_labels()


## Lane width = song length at the current zoom (plus room to grow), never narrower than the view.
func _relayout_lanes() -> void:
	var w := maxf(TrackManager.song_steps * TrackLane.px_per_step + 16 * 4 * TrackLane.px_per_step, _hscroll.size.x - 4.0)
	for lane in _lane_nodes:
		lane.custom_minimum_size = Vector2(w, ROW_H)
		lane.queue_redraw()
	_ruler.custom_minimum_size = Vector2(w, RULER_H)
	_ruler.queue_redraw()
	# the empty-song message sits in the middle of the visible timeline area
	_empty.custom_minimum_size = Vector2(maxf(_hscroll.size.x - 8.0, 100.0), maxf(_vscroll.size.y - 16.0, 150.0))


func _make_head(t: Track) -> Control:
	var col := TrackManager.color_of(t)
	var head := PanelContainer.new()
	head.custom_minimum_size = Vector2(HEAD_W, ROW_H)
	var hs := StudioTheme.box(Color("232932"), 6, 0, Color.TRANSPARENT, 6)
	hs.border_width_left = 4
	hs.border_color = col
	hs.content_margin_top = 3
	hs.content_margin_bottom = 3
	head.add_theme_stylebox_override("panel", hs)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 2)
	head.add_child(stack)

	# top line: picture + name (tap = open), mute, solo, menu
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 3)
	stack.add_child(top)
	var art := InstrumentArt.new()
	art.custom_minimum_size = Vector2(22, 22)
	art.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	art.tint = col
	if t.kind == "melodic":
		art.kind = InstrumentArt.kind_of(InstrumentManager.get_by_id(t.instrument_id))
	else:
		art.kind = "drum" if t.kind == "drums" else "mic"
	top.add_child(art)
	var name_btn := Button.new()
	name_btn.text = t.name
	name_btn.flat = true
	name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_btn.clip_text = true
	name_btn.focus_mode = Control.FOCUS_NONE
	name_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_btn.add_theme_font_size_override("font_size", 12)
	name_btn.add_theme_color_override("font_color", col)
	name_btn.tooltip_text = "Open this track"
	name_btn.pressed.connect(func(): open_track.emit(t))
	top.add_child(name_btn)
	var mute := IconButton.create("speaker" if not t.muted else "muted", "Mute this track", Vector2(22, 22))
	mute.toggle_mode = true
	mute.button_pressed = t.muted
	mute.add_theme_stylebox_override("pressed", StudioTheme.box(Color("5a6272"), 8, 0, Color.TRANSPARENT, 4))
	mute.toggled.connect(func(on: bool):
		t.muted = on
		mute.icon_name = "muted" if on else "speaker"
		name_btn.add_theme_color_override("font_color", Color(col, 0.45) if on else col)
		TrackManager.mix_changed())
	if t.muted:
		name_btn.add_theme_color_override("font_color", Color(col, 0.45))
	top.add_child(mute)
	var solo := IconButton.create("solo", "Solo: hear only this track in the song", Vector2(22, 22))
	solo.toggle_mode = true
	solo.button_pressed = t.solo
	solo.glyph.glyph_color = Color("1a1f28") if t.solo else Color.WHITE
	solo.add_theme_stylebox_override("pressed", StudioTheme.box(Color("e8b04a"), 6, 0, Color.TRANSPARENT, 4))
	solo.toggled.connect(func(on: bool):
		t.solo = on
		solo.glyph.glyph_color = Color("1a1f28") if on else Color.WHITE
		TrackManager.mix_changed())
	top.add_child(solo)

	# bottom line: play, volume in the track's colour, delete
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 4)
	stack.add_child(bottom)
	var play := IconButton.create("play", "Play only this track (from its first note)", Vector2(22, 22))
	play.pressed.connect(func(): _play_one(t))
	bottom.add_child(play)
	_play_btns[t] = play
	var vol := HSlider.new()
	vol.min_value = 0.0
	vol.max_value = 1.0
	vol.step = 0.01
	vol.value = t.volume
	vol.focus_mode = Control.FOCUS_NONE
	vol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vol.custom_minimum_size = Vector2(0, 14)
	vol.tooltip_text = "Volume"
	var rail := StudioTheme.box(Color("0c0f14"), 3, 0, Color.TRANSPARENT, 0)
	rail.content_margin_top = 3
	rail.content_margin_bottom = 3
	var fill := StudioTheme.box(col, 3, 0, Color.TRANSPARENT, 0)
	fill.content_margin_top = 3
	fill.content_margin_bottom = 3
	vol.add_theme_stylebox_override("slider", rail)
	vol.add_theme_stylebox_override("grabber_area", fill)
	vol.add_theme_stylebox_override("grabber_area_highlight", fill)
	var knob := StudioTheme.circle(12, Color.WHITE)
	vol.add_theme_icon_override("grabber", knob)
	vol.add_theme_icon_override("grabber_highlight", knob)
	vol.value_changed.connect(func(x: float):
		t.volume = x
		TrackManager.apply_mix())
	bottom.add_child(vol)
	var del := IconButton.create("trash", "Delete this track", Vector2(22, 22))
	del.pressed.connect(func(): _ask_delete(t))
	bottom.add_child(del)
	return head


func _play_one(t: Track) -> void:
	if t.has_content():
		TrackManager.play_only(t)


# ------------------------------------------------- per-track popups
func _build_popups() -> void:
	_mix_popup = TrackMixPopup.new()
	add_child(_mix_popup)
	_add_popup = AddChoicePopup.new()
	_add_popup.chosen.connect(_on_add_chosen)
	add_child(_add_popup)

	_delete_dialog = ConfirmationDialog.new()
	_delete_dialog.confirmed.connect(func():
		if _menu_track:
			Transport.stop()
			TrackManager.remove_track(_menu_track))
	add_child(_delete_dialog)


func _on_add_chosen(kind: String) -> void:
	match kind:
		"instrument":
			add_instrument_requested.emit()
		"loop":
			loop_builder_requested.emit()
		"voice":
			add_voice_requested.emit()
		"import":
			import_audio_requested.emit()


func _ask_delete(t: Track) -> void:
	_menu_track = t
	_delete_dialog.dialog_text = "Delete \"%s\" and everything in it?\n(Undo brings it back.)" % t.name
	_delete_dialog.popup_centered()
