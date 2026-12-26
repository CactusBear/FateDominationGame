extends Node

const Authoring = preload("res://scripts/ai_card/authoring.gd")
const Store = preload("res://scripts/ai_card/draft_store.gd")
const Prompt = preload("res://scripts/ai_card/prompt_context.gd")

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.has("--ai-card-baseline"):
		get_tree().quit(2)
		return
	# 定长前缀避免 Windows 管道短行截断及读过 EOF 后的填充字节。
	var size := OS.read_buffer_from_stdin(8).get_string_from_ascii().to_int()
	if size <= 0 or size > 1048576:
		get_tree().quit(2)
		return
	var request = JSON.parse_string(OS.read_buffer_from_stdin(size).get_string_from_utf8())
	if request is Dictionary and request.get("arguments") is Dictionary:
		var recovery := preload("res://scripts/ai_card/transaction.gd").new().recover()
		if not recovery.ok:
			print("CARD_MCP ", JSON.stringify(recovery))
			get_tree().quit()
			return
		var core = Authoring.new(args[1]) if args.size() > 1 and args[1].is_absolute_path() else Authoring.new()
		var result := _call(core, request.name, request.arguments)
		print("CARD_MCP ", JSON.stringify(result, "", false, true))
	get_tree().quit()

func _call(core: Authoring, name: String, args: Dictionary) -> Dictionary:
	match name:
		"capabilities":
			return {"ok":true, "versions":core.catalog.versions(), "protocol_version":Store.PROTOCOL_VERSION,
				"kinds":core.catalog.slots("").keys(), "draft_kinds":Store.DRAFT_KINDS,
				"required":Store.REQUIRED_FIELDS, "max_draft_bytes":Store.MAX_BYTES, "max_draft_depth":Store.MAX_DEPTH}
		"list_cards":
			var query: String = args.get("query", "")
			var cards := core.patch.list_cards(args.get("kind", ""))
			var matches := cards.filter(func(row): return row.name.findn(query) >= 0 or query.is_empty())
			return {"ok":true, "versions":core.catalog.versions(), "cards":_page(matches, args)}
		"read_card":
			var source := core.patch.read_card(args.id)
			source.versions = core.catalog.versions()
			return source
		"query_rules":
			var info := core.catalog.query(args.kind, args.get("host", ""), args.get("position", "funcs"),
				args.get("nested", false), args.get("operation", ""))
			info.ok = true
			var guide := Prompt.definition_guide(args.kind)
			if guide != "": info.guide = guide
			if info.has("operations"):
				info.operations = _page(info.operations.values(), args)
			return info
		"submit_draft":
			for key in args.input:
				if not Store.REQUIRED_FIELDS.has(key) and key not in ["base", "format"]:
					return {"ok":false, "code":"invalid_arguments", "message":"仅接受草稿协议字段"}
			return core.submit(args.input, args.get("expected_revision"))
		"review_draft":
			return preload("res://scripts/ai_card/review.gd").new(core).preview(args.draft_id)
		"publish_preview":
			return preload("res://scripts/ai_card/review.gd").new(core, true).preview(args.draft_id)
		"publish_result":
			var tx := preload("res://scripts/ai_card/transaction.gd").new()
			var result := tx.result_for(args.request_id)
			if result.get("code") == "pending":
				var recovery := tx.recover()
				if not recovery.ok: return recovery
				result = tx.result_for(args.request_id)
			if result.is_empty(): return {"ok":false, "code":"unknown_request", "message":"未找到发布记录，请核对请求号和卡库。"}
			return result.merged({"request_id":args.request_id})
		"publish_commit":
			return preload("res://scripts/ai_card/review.gd").new(core, true).commit_approved(args.draft_id, args.request_id, args.fingerprint, args.permit)
		"validate_draft", "preview_draft":
			var saved := core.store.load_draft(args.draft_id)
			if not saved.ok: return saved
			var result := core.evaluate(saved.draft)
			result.draft = saved.draft
			if name == "validate_draft": result.erase("preview")
			return result
	return {"ok":false, "code":"unknown_tool"}

func _page(rows: Array, args: Dictionary) -> Dictionary:
	var start := mini(rows.size(), int(args.get("offset", 0)))
	var end := mini(rows.size(), start + int(args.get("limit", 10)))
	return {"items":rows.slice(start, end), "total":rows.size(), "next_offset":end if end < rows.size() else null}
