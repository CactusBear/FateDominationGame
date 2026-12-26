extends RefCounted
## 展示时保留数值与单位间距，并禁止在中文闭标点前换行。

static var _number_unit := RegEx.create_from_string("[0-9０-９]([ \\t]*)(点魔力|点战果|张牌|\\p{Han}|[%％])")
static var _short_term := RegEx.create_from_string("「[\\p{Han}]{1,8}」")
static var _before_closing_mark := RegEx.create_from_string("([^\\s\\x{2060}])(?=[、，。！？；：）》〉」』】〕］｝…])")


static func keep_together(text: String) -> String:
	var formatted := text
	var amounts := _number_unit.search_all(formatted)
	amounts.reverse()
	for amount in amounts:
		var gap := "\u2060" if amount.get_string(1).is_empty() else "\u00a0"
		formatted = formatted.substr(0, amount.get_start(1)) + gap + _join(amount.get_string(2)) + formatted.substr(amount.get_end())
	var terms := _short_term.search_all(formatted)
	terms.reverse()
	for term in terms:
		formatted = formatted.substr(0, term.get_start()) + _join(term.get_string()) + formatted.substr(term.get_end())
	return _before_closing_mark.sub(formatted, "$1\u2060", true)


static func _join(text: String) -> String:
	return "\u2060".join(text.split(""))
