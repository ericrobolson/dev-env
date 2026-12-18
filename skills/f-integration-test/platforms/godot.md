# Godot

The movie writer renders the game itself, so it needs no screen permission, but it does open a window (`--headless` cannot record). On macOS the binary is usually `/Applications/Godot*.app/Contents/MacOS/Godot`. Import first with `--headless --import`, and build C# projects first. Write one driver script per case in `RUN/scripts/`:

```gdscript
extends SceneTree

func _initialize():
	run()

func click(node: Control):
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = node.get_global_rect().get_center()
		e.global_position = e.position
		root.push_input(e, true)
		await create_timer(0.2).timeout

func run():
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	await click(main.get_node("AddPoint"))
	await create_timer(1.0).timeout
	var label: Label = main.get_node("Score")
	root.get_texture().get_image().save_png("/absolute/run/folder/cases/01-add-point/score.png")
	print("BOX ", label.get_global_rect())
	print("RESULT ", label.text == "Score: 1", " ", label.text)
	quit(0 if label.text == "Score: 1" else 1)
```

```sh
"$GODOT" --path <project> --script RUN/scripts/add_point.gd \
  --write-movie RUN/cases/01-add-point/video.avi --fixed-fps 30
```

- For gameplay, use `Input.action_press("jump")` and `Input.action_release("jump")`.
- Reach autoloads with `root.get_node("Name")`; their global names do not compile in a `--script` file.
- If the game scales its viewport, convert boxes to the pixels of the saved image.
- A script error can leave Godot running. Watch the output, and stop it by PID if it hangs.
