class_name SetLocation
extends RefCounted

#把玩家放到指定位置（部署、效果搬运、常规移动都走这里落地）。
#参数语义：
#  is_move      这一次是不是"一次常规移动"。规则上只有常规移动才受目标区域
#               _can_move_to 的限制；部署与效果造成的落位传 false，不受该限制。
#  ignore_limit 是否忽略落点的人数上限(_pl_num_limit)。需要无视站位上限的效果传 true。
#落点所属战区从 location 自己的 from 取：MapData._init() 与 load_locations() 都已把
#BaseLocation.from 接好，不必遍历 MapData.areas 反查（遍历法在落点不属于
#任何区域时会取到 null 并崩溃）
#返回是否真正落位。调用方（如 Deploy）据此决定要不要记"部署成功"这类后续事实，
#不能无条件记——位置满/不可移入时实际没动，却记一条部署会把失败当成功
func exec(setted_location:BaseLocation, player_id:int = -1, is_move:bool = true, ignore_limit:bool = false, check_area_lock:bool = true, context:Variant = null, ignore_cannot_move_to:bool = false) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context):
		return false
	if setted_location == null:
		return false
	var resolved:Dictionary = RegisterObjectEffects.resolved_player_id(player_id, context)
	if not resolved.ok:
		return false
	player_id = resolved.id
	var origin:Dictionary = capture_location_origin(player_id, context)
	if origin.is_empty():
		return false
	var player_data:Dictionary = origin.player
	if not current_map_location(setted_location):
		return false
	if !ignore_limit and setted_location._pl_num_limit != -1 and setted_location._pl_num_limit <= setted_location._players.size():
		#show("目标位置已满")
		return false
	var area := setted_location.get_from() as BaseMapArea
	var old_loc_for_lock = player_data.get("location") as BaseLocation
	var old_area_for_lock := old_loc_for_lock.get_from() as BaseMapArea if old_loc_for_lock != null else null
	if area != null and area._can_move_to == false and (is_move or (check_area_lock and not ignore_cannot_move_to and old_area_for_lock != area)):
		#show("无法移动至此区域")
		return false
	#area_locked 约束普通、令咒和效果移动；部署调用方显式 check_area_lock=false。
	#人数上限与常规禁入仍是独立开关，不能靠 is_move=false 偷渡移动锁。
	if check_area_lock and area_locked(area):
		return false
	if check_area_lock:
		var old_loc = player_data.get("location") as BaseLocation
		if old_loc != null and old_loc != setted_location and area_locked(old_loc.get_from() as BaseMapArea):
			#show("无法离开此区域")
			return false
	#离开旧位置：把玩家从旧位置的_players里摘掉，否则旧位置的人数永远只增不减，
	#部署上限判定(_pl_num_limit)和"该位置有几人"的展示都会失真
	var old_location = player_data.get("location") as BaseLocation
	# 成员与两端地点必须仍属于当前对象图；落位不承担实体创建。
	if not location_origin_is_current(origin, old_location) \
			or not current_map_location(setted_location) \
			or (old_location != null and not current_map_location(old_location)):
		return false
	var seats_before:Array = track_seats_before(old_location, setted_location)
	if old_location != null:
		old_location._players.erase(player_id)
	player_data["location"] = setted_location
	ReplayChanges.track_container(player_data)
	if !setted_location._players.has(player_id):
		setted_location._players.append(player_id)
	track_seats_after(seats_before)

	#日志：谁去了哪个战区、从哪来、是不是常规移动。
	#SetLocation 是通用落地点（常规移动/部署/效果搬运都走这里），它只知道 is_move，
	#不知道落位到底是"部署"还是"效果搬运"，所以只记中性的"位置变化" + is_move 事实；
	#"部署"这个规则动作由 Deploy 入口自己记，不从"不是移动"反推
	var old_area_name := ""
	if old_location != null:
		var old_area := old_location.get_from() as BaseMapArea
		if old_area != null:
			old_area_name = str(old_area._area_name)
	GameLog.record("move", player_id, -1,
		str(area._area_name) if area != null else "", null,
		["move"], {"is_move": is_move, "from_area": old_area_name})
	#日志与时点都可同步重入；来源失效只拒旧尾部，不回滚已经写入的对象图。
	if not location_origin_is_current(origin, setted_location):
		return false
	#进入/离开地点是比常规移动更宽的事实（部署、效果搬运都算），带落点/旧位置作来源派发
	if old_location != setted_location:
		if old_location != null:
			TimePointChecker.dynamic_time_point([TimePoints.LEAVE_LOCATION], player_id, old_location, context)
		# LEAVE 可重入并换局/换位置，不把旧链的 ENTER 派给新的主体。
		if not location_origin_is_current(origin, setted_location):
			return false
		TimePointChecker.dynamic_time_point([TimePoints.ENTER_LOCATION], player_id, setted_location, context)
		if not location_origin_is_current(origin, setted_location):
			return false
	return true


const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

#录像用：席位名单写入前取一次快照，写入后按地点逐个记账。未录像时返回空数组、不做任何事。
#RemoveFromBoard 同样改席位，共用这一对函数。
static func track_seats_before(a:BaseLocation, b:BaseLocation) -> Array:
	if ReplayChanges.active() == null: return []
	var result:Array = [player_locations()]
	for loc in [a, b]:
		if loc != null and not result.slice(1).has(loc):
			result.append(loc)
	return result

static func track_seats_after(before:Array) -> void:
	if before.is_empty(): return
	# 玩家位置汇总是派生视图（D52.3）：源字段是各玩家 location，不单独记变化。
	# 席位名单是原地改的同一个数组：按容器内容变化上报（与时点库同一入口），不再传副本冒充「字段换了新数组」。
	for loc in before.slice(1):
		ReplayChanges.track_container(loc._players)

#全体玩家位置 {玩家号: 地点或 null}，录像读写共用。
static func player_locations() -> Dictionary:
	var result:Dictionary = {}
	for id in GameData.player_data_library:
		result[id] = GameData.player_data_library[id].get("location")
	return result

#回放写回用：只改已登记玩家的位置字段，不建玩家条目。
static func write_player_locations(value:Dictionary) -> bool:
	for id in value:
		var data:Dictionary = GameDataManager.find_player_data(int(id))
		if data.is_empty() or not (value[id] == null or value[id] is BaseLocation):
			return false
		data["location"] = value[id]
	return true


#仅保存本次调用的原引用，不签票、不克隆规则状态，也不是可恢复事务。
#SetLocation/MoveLocation 共用；额外席位在入口前已声明即进入同一原图。
static func capture_location_origin(player_id:int, context:Variant) -> Dictionary:
	if not RegisterObjectEffects.source_is_current(context):
		return {}
	var player:Dictionary = GameDataManager.find_player_data(player_id)
	if player.is_empty():
		return {}
	var areas:Array = []
	for area:BaseMapArea in MapData.areas:
		var locations:Array = []
		for location:BaseLocation in area._locations:
			locations.append({"location":location, "seats":location._players, "area":location.get_from()})
		areas.append({"area":area, "locations":area._locations, "items":locations})
	return {"context":context, "id":player_id, "player":player,
		"library":GameData.player_data_library, "members":GameData.player_data_library.duplicate(),
		"map":MapData.areas, "areas":areas}


#只消费原来源和容器 identity；expected_location 区分首写前/合法落位后。
#不按等值字典或等值数组迁移，不从当前局刷新快照；席位内容仍由原落位规则维护。
static func location_origin_is_current(origin:Dictionary, expected_location:BaseLocation) -> bool:
	if origin.is_empty() or not RegisterObjectEffects.source_is_current(origin.context):
		return false
	if not is_same(origin.library, GameData.player_data_library) \
			or not is_same(origin.map, MapData.areas) \
			or origin.members.size() != GameData.player_data_library.size() \
			or origin.areas.size() != MapData.areas.size():
		return false
	for id in origin.members:
		if not is_same(origin.members[id], GameDataManager.find_player_data(id)):
			return false
	if not is_same(origin.player, GameDataManager.find_player_data(origin.id)) \
			or origin.player.get("location") != expected_location:
		return false
	for index:int in range(origin.areas.size()):
		var entry:Dictionary = origin.areas[index]
		var area:BaseMapArea = entry.area
		if not is_same(area, MapData.areas[index]) or not is_same(entry.locations, area._locations) \
				or entry.items.size() != area._locations.size():
			return false
		for slot:int in range(entry.items.size()):
			var item:Dictionary = entry.items[slot]
			var location:BaseLocation = item.location
			if not is_same(location, area._locations[slot]) or not is_same(item.seats, location._players) \
					or not is_same(item.area, location.get_from()):
				return false
	return true


#战区锁的效果名（如固有结界的"不能移动至此也不能离开"）。
#所有事件牌写同一个效果名，锁哪块战场由牌挂在哪决定，这里不写死任何战区
const AREA_LOCKED := "area_locked"


#战区是否被锁。静态查询：落位、移动、效果的位置选择、界面金框与 AI 选点共用这一处判据
static func area_locked(area:BaseMapArea) -> bool:
	if area == null:
		return false
	return MapAreaHasEffect.new().exec(area, AREA_LOCKED)


# 地点来源只认当前地图对象，不以战区名字或席位序号认证旧实例。
static func current_map_location(location:BaseLocation) -> bool:
	if location == null:
		return false
	var area := location.get_from() as BaseMapArea
	return area != null and MapData.areas.has(area) and area._locations.has(location)


#玩家从当前位置移动到目标战区时挡住他的那块被锁战区：出发战区优先，其次目标战区；没有被挡返回 null。
#与 exec 的锁判定同一口径（目标被锁不能进入，出发地被锁不能离开）。部署不是移动，不走这里
# 这里读取字面传入 ID（包括 -1），不解析哨兵；null 不是有效成员证明。
# 消费者必须先验证实际 trigger_id，不能以“没有锁”授权未知主体。
static func locked_area_for_move(player_id:int, target_area:BaseMapArea) -> BaseMapArea:
	var player_data:Dictionary = GameDataManager.find_player_data(player_id)
	if player_data.is_empty():
		return null
	var loc = player_data.get("location")
	var origin:BaseMapArea = loc.get_from() as BaseMapArea if loc is BaseLocation else null
	if area_locked(origin):
		return origin
	if area_locked(target_area):
		return target_area
	return null
