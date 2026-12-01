extends SceneTree

# Writes every class the loaded extensions registered, as Godot sees it, to res://api.txt.
# Argument names are left out: callers bind by method name and position, so renaming a
# parameter is not an API change and should not show up as one.

func _init() -> void:
	var expected := FileAccess.get_file_as_string("res://.godot/extension_list.cfg").split("\n", false).size()
	var loaded := GDExtensionManager.get_loaded_extensions()
	if loaded.size() != expected:
		_fail("%d of %d extensions loaded: %s" % [loaded.size(), expected, loaded])
		return

	var classes: Array[String] = []
	for cls in ClassDB.get_class_list():
		if ClassDB.class_get_api_type(cls) == ClassDB.API_EXTENSION:
			classes.append(cls)
	if classes.is_empty():
		_fail("extensions loaded but registered no classes")
		return
	classes.sort()

	var lines: PackedStringArray = []
	for cls in classes:
		lines.append("%s : %s" % [cls, ClassDB.get_parent_class(cls)])
		lines.append_array(_sorted(_members(cls)))
	FileAccess.open("res://api.txt", FileAccess.WRITE).store_string("\n".join(lines) + "\n")
	print("%d classes from %d extensions" % [classes.size(), loaded.size()])
	quit(0)


func _members(cls: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for m in ClassDB.class_get_method_list(cls, true):
		out.append("\tmethod %s(%s) -> %s" % [m.name, _types(m.args), _type(m.return)])
	for s in ClassDB.class_get_signal_list(cls, true):
		out.append("\tsignal %s(%s)" % [s.name, _types(s.args)])
	for p in ClassDB.class_get_property_list(cls, true):
		if p.usage & (PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP):
			continue
		out.append("\tproperty %s: %s" % [p.name, _type(p)])
	for c in ClassDB.class_get_integer_constant_list(cls, true):
		out.append("\tconst %s = %d" % [c, ClassDB.class_get_integer_constant(cls, c)])
	return out


func _types(args: Array) -> String:
	return ", ".join(args.map(_type))


func _type(info: Dictionary) -> String:
	if info.type == TYPE_NIL:
		return "Variant" if info.usage & PROPERTY_USAGE_NIL_IS_VARIANT else "void"
	if info.type == TYPE_OBJECT and info.class_name != "":
		return info.class_name
	return type_string(info.type)


func _sorted(items: PackedStringArray) -> PackedStringArray:
	var arr := Array(items)
	arr.sort()
	return PackedStringArray(arr)


func _fail(message: String) -> void:
	printerr("::error::" + message)
	quit(1)
