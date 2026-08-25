-- 按事件取玩家对象（无效则返回 nil）
local function get_player(event)
  if not event or not event.player_index then
    return nil
  end

  local player = game.get_player(event.player_index)
  if not player or not player.valid then
    return nil
  end

  return player
end

-- 判断是否为正整数
local function is_positive_integer(value)
  return type(value) == "number" and value > 0 and value == math.floor(value)
end

-- 该配方是否支持即时手搓（单一物品产物、无概率/区间、全物品原料）
local function is_supported_recipe(recipe)
  if not recipe or not recipe.valid or not recipe.enabled or recipe.hidden then
    return false
  end

  if #recipe.products ~= 1 then
    return false
  end

  local product = recipe.products[1]
  if not product or product.type ~= "item" then
    return false
  end

  if product.probability and product.probability ~= 1 then
    return false
  end

  if product.amount_min and product.amount_max and product.amount_min ~= product.amount_max then
    return false
  end

  for _, ingredient in ipairs(recipe.ingredients) do
    if ingredient.type ~= "item" then
      return false
    end
  end

  return true
end

-- 取产物固定数量
local function get_product_amount(product)
  if not product then
    return nil
  end

  if product.amount then
    return product.amount
  end

  if product.amount_min and product.amount_max and product.amount_min == product.amount_max then
    return product.amount_min
  end

  return nil
end

-- 取受支持配方的产物{名称,数量}
local function get_supported_recipe_product(recipe)
  if not is_supported_recipe(recipe) then
    return nil
  end

  local product = recipe.products[1]
  local amount = get_product_amount(product)
  if not is_positive_integer(amount) then
    return nil
  end

  return {
    name = product.name,
    amount = amount
  }
end

-- 玩家角色能否手搓该配方（类别匹配）
local function can_player_handcraft_recipe(player, recipe)
  if not player or not recipe or not recipe.valid then
    return false
  end

  local character = player.character
  if not character or not character.valid or not character.prototype then
    return false
  end

  local categories = character.prototype.crafting_categories
  if not categories then
    return false
  end

  for category, enabled in pairs(categories) do
    if enabled then
      local ok, has_category = pcall(function()
        return recipe.has_category(category)
      end)
      if ok and has_category then
        return true
      end
    end
  end

  return false
end

-- 累加物品计数
local function add_item_count(contents, name, count)
  if not name or not is_positive_integer(count) then
    return
  end

  contents[name] = (contents[name] or 0) + count
end

-- 合并事件中已扣除的物品（兼容 userdata/table）
local function merge_removed_items(contents, removed_items)
  if not removed_items then
    return
  end

  if type(removed_items) == "userdata" then
    local added_from_userdata = false

    if removed_items.get_contents then
      local ok, inventory_contents = pcall(removed_items.get_contents)
      if ok and type(inventory_contents) == "table" then
        for name, count in pairs(inventory_contents) do
          add_item_count(contents, name, count)
          added_from_userdata = true
        end
      end
    end

    local ok_length, length = pcall(function()
      return #removed_items
    end)
    if ok_length and is_positive_integer(length) then
      for i = 1, length do
        local stack = removed_items[i]
        if stack and stack.valid_for_read and stack.name and is_positive_integer(stack.count) then
          add_item_count(contents, stack.name, stack.count)
          added_from_userdata = true
        end
      end
    end

    if not added_from_userdata then
      local ok_pairs = pcall(function()
        for key, value in pairs(removed_items) do
          if type(key) == "string" and is_positive_integer(value) then
            add_item_count(contents, key, value)
          elseif type(value) == "table" then
            add_item_count(contents, value.name, value.count)
          elseif type(value) == "userdata" and value.valid_for_read and value.name and is_positive_integer(value.count) then
            add_item_count(contents, value.name, value.count)
          end
        end
      end)
      if ok_pairs then
        return
      end
    end

    return
  end

  if type(removed_items) ~= "table" then
    return
  end

  for key, value in pairs(removed_items) do
    if type(key) == "string" and is_positive_integer(value) then
      add_item_count(contents, key, value)
    elseif type(value) == "table" then
      add_item_count(contents, value.name, value.count)
    elseif type(value) == "userdata" and value.valid_for_read and value.name and is_positive_integer(value.count) then
      add_item_count(contents, value.name, value.count)
    end
  end
end

-- 取玩家背包 + 已扣除物品的可用清单
local function get_initial_available_contents(player, removed_items)
  local inventory = player.get_main_inventory()
  if not inventory or not inventory.valid then
    return nil
  end

  local contents = {}
  for name, count in pairs(inventory.get_contents()) do
    if is_positive_integer(count) then
      contents[name] = count
    end
  end

  merge_removed_items(contents, removed_items)

  return contents
end

-- 计算配方优先度（同名>主产物>其它）
local function get_recipe_priority(recipe, product_name)
  if not recipe or not recipe.valid then
    return 0
  end

  if recipe.name == product_name then
    return 3
  end

  local ok_main_product, main_product = pcall(function()
    return recipe.main_product
  end)
  if ok_main_product and main_product then
    if type(main_product) == "string" and main_product == product_name then
      return 2
    end

    if type(main_product) == "table" and main_product.name == product_name then
      return 2
    end
  end

  return 1
end

-- 构建 产物名→最佳手搓配方 索引
local function build_recipe_index(player, top_recipe)
  local index = {}
  local priority = {}

  if top_recipe and top_recipe.valid then
    local top_product = get_supported_recipe_product(top_recipe)
    if top_product then
      index[top_product.name] = top_recipe
      priority[top_product.name] = 100
    end
  end

  for _, recipe in pairs(player.force.recipes) do
    local product = get_supported_recipe_product(recipe)
    if product and can_player_handcraft_recipe(player, recipe) then
      local score = get_recipe_priority(recipe, product.name)
      local current = priority[product.name] or 0
      if score > current then
        index[product.name] = recipe
        priority[product.name] = score
      end
    end
  end

  return index
end

-- 记录物品增减量（归零则清除）
local function add_delta(delta, item_name, count)
  if count == 0 then
    return
  end

  delta[item_name] = (delta[item_name] or 0) + count
  if delta[item_name] == 0 then
    delta[item_name] = nil
  end
end

-- 取势力物品生产统计
local function get_item_production_statistics(player)
  if not player or not player.force or not player.surface then
    return nil
  end

  local ok, statistics = pcall(function()
    return player.force.get_item_production_statistics(player.surface)
  end)
  if ok and statistics then
    return statistics
  end

  return nil
end

-- 判断物品过滤器是否匹配物品名
local function item_filter_matches_name(item_filter, item_name)
  if type(item_filter) == "string" then
    return item_filter == item_name
  end

  if type(item_filter) ~= "table" then
    return false
  end

  if item_filter.name ~= item_name then
    return false
  end

  return not item_filter.quality or item_filter.quality == "normal"
end

-- 科技前置是否全部已研究
local function prerequisites_are_researched(technology)
  if not technology.prerequisites then
    return true
  end

  for _, prerequisite in pairs(technology.prerequisites) do
    if prerequisite and prerequisite.valid and not prerequisite.researched then
      return false
    end
  end

  return true
end

-- 按产出量自动触发 craft-item 类研究科技
local function maybe_unlock_craft_item_trigger_technologies(force, statistics, crafted_items)
  if not force or not statistics or not crafted_items then
    return
  end

  for _, technology in pairs(force.technologies) do
    if technology.valid and technology.enabled and not technology.researched and prerequisites_are_researched(technology) then
      local prototype = technology.prototype
      local trigger = prototype and prototype.research_trigger
      if trigger and trigger.type == "craft-item" then
        for item_name, _ in pairs(crafted_items) do
          if item_filter_matches_name(trigger.item, item_name) then
            local required_count = trigger.count or 1
            local ok, produced_count = pcall(function()
              return statistics.get_input_count(item_name)
            end)
            if ok and type(produced_count) == "number" and produced_count >= required_count then
              technology.researched = true
              break
            end
          end
        end
      end
    end
  end
end

-- 将即时产出记入生产统计并尝试触发研究
local function register_crafted_items(player, crafted_items)
  if not crafted_items or next(crafted_items) == nil then
    return
  end

  local statistics = get_item_production_statistics(player)
  if not statistics then
    return
  end

  for item_name, count in pairs(crafted_items) do
    if is_positive_integer(count) then
      pcall(function()
        statistics.on_flow(item_name, count)
      end)
    end
  end

  maybe_unlock_craft_item_trigger_technologies(player.force, statistics, crafted_items)
end

-- 从可用清单消耗原料
local function consume_available(context, item_name, required_count)
  if required_count <= 0 then
    return 0
  end

  local available_count = context.available[item_name] or 0
  local used = math.min(available_count, required_count)
  if used > 0 then
    context.available[item_name] = available_count - used
    add_delta(context.delta, item_name, -used)
    required_count = required_count - used
  end

  return required_count
end

-- 递归解决物品需求（含中间产物）
local function resolve_item_requirement(context, item_name, required_count)
  required_count = consume_available(context, item_name, required_count)
  if required_count <= 0 then
    return true
  end

  local recipe = context.recipes[item_name]
  if not recipe then
    return false
  end

  if context.resolving[item_name] then
    return false
  end

  local product = get_supported_recipe_product(recipe)
  if not product or product.name ~= item_name then
    return false
  end

  local crafts = math.ceil(required_count / product.amount)
  if not is_positive_integer(crafts) then
    return false
  end

  context.resolving[item_name] = true

  for _, ingredient in ipairs(recipe.ingredients) do
    if ingredient.type ~= "item" or not ingredient.name or not is_positive_integer(ingredient.amount) then
      context.resolving[item_name] = nil
      return false
    end

    local ingredient_needed = ingredient.amount * crafts
    if not resolve_item_requirement(context, ingredient.name, ingredient_needed) then
      context.resolving[item_name] = nil
      return false
    end
  end

  context.resolving[item_name] = nil

  local produced = product.amount * crafts
  context.available[item_name] = (context.available[item_name] or 0) + produced
  add_delta(context.delta, item_name, produced)
  add_item_count(context.crafted, product.name, produced)

  return consume_available(context, item_name, required_count) == 0
end

-- 构建完整即时手搓计划（delta 与产出清单）
local function build_crafting_plan(player, recipe, craft_count, removed_items)
  if not is_positive_integer(craft_count) then
    return nil
  end

  local product = get_supported_recipe_product(recipe)
  if not product then
    return nil
  end

  local available = get_initial_available_contents(player, removed_items)
  if not available then
    return nil
  end

  local context = {
    available = available,
    crafted = {},
    delta = {},
    recipes = build_recipe_index(player, recipe),
    resolving = {}
  }

  for _, ingredient in ipairs(recipe.ingredients) do
    if ingredient.type ~= "item" or not ingredient.name or not is_positive_integer(ingredient.amount) then
      return nil
    end

    local total_needed = ingredient.amount * craft_count
    if not resolve_item_requirement(context, ingredient.name, total_needed) then
      return nil
    end
  end

  local total_product = product.amount * craft_count
  add_delta(context.delta, product.name, total_product)
  add_item_count(context.crafted, product.name, total_product)

  return context.delta, context.crafted
end

-- 兜底：仅按配方原料/产物计算 delta
local function build_basic_crafting_delta(recipe, craft_count, removed_items)
  if not is_positive_integer(craft_count) then
    return nil
  end

  local product = get_supported_recipe_product(recipe)
  if not product then
    return nil
  end

  local consumed = {}
  merge_removed_items(consumed, removed_items)

  if next(consumed) == nil then
    for _, ingredient in ipairs(recipe.ingredients) do
      if ingredient.type ~= "item" or not ingredient.name or not is_positive_integer(ingredient.amount) then
        return nil
      end
      add_item_count(consumed, ingredient.name, ingredient.amount * craft_count)
    end
  end

  if next(consumed) == nil then
    return nil
  end

  local delta = {}
  for name, count in pairs(consumed) do
    add_delta(delta, name, -count)
  end

  add_delta(delta, product.name, product.amount * craft_count)
  return delta, {[product.name] = product.amount * craft_count}
end

-- 在玩家手搓队列中查找对应条目
local function find_queue_entry(player, recipe_name, queued_count)
  local queue = player.crafting_queue
  if not queue then
    return nil
  end

  for i = #queue, 1, -1 do
    local entry = queue[i]
    if entry.recipe == recipe_name and entry.count >= queued_count and not entry.prerequisite then
      return entry
    end
  end

  for i = #queue, 1, -1 do
    local entry = queue[i]
    if entry.recipe == recipe_name and entry.count >= queued_count then
      return entry
    end
  end

  return nil
end

-- 失败时归还已扣除物品
local function restore_removed_items(player, removed_items)
  for _, stack in ipairs(removed_items) do
    if stack.count > 0 then
      player.insert(stack)
    end
  end
end

-- 失败时收回已插入物品
local function rollback_inserted_items(player, inserted_items)
  for _, stack in ipairs(inserted_items) do
    if stack.count > 0 then
      player.remove_item(stack)
    end
  end
end

-- 应用物品增减（失败自动回滚）
local function apply_delta(player, delta)
  local removals = {}
  local insertions = {}

  for name, change in pairs(delta) do
    if change < 0 then
      removals[#removals + 1] = {name = name, count = -change}
    elseif change > 0 then
      insertions[#insertions + 1] = {name = name, count = change}
    end
  end

  local removed_items = {}
  for _, stack in ipairs(removals) do
    local removed = player.remove_item(stack)
    if removed ~= stack.count then
      restore_removed_items(player, removed_items)
      if removed > 0 then
        player.insert({name = stack.name, count = removed})
      end
      return false
    end
    removed_items[#removed_items + 1] = stack
  end

  local inserted_items = {}
  for _, stack in ipairs(insertions) do
    local inserted = player.insert(stack)
    if inserted ~= stack.count then
      inserted_items[#inserted_items + 1] = {name = stack.name, count = inserted}
      rollback_inserted_items(player, inserted_items)
      restore_removed_items(player, removed_items)
      return false
    end
    inserted_items[#inserted_items + 1] = stack
  end

  return true
end

-- 递归保护：在 on_pre_player_crafted_item 处理器内调用 begin_crafting 会同步再次触发本事件。
-- 兜底重排队期间必须屏蔽嵌套处理，否则 cancel→begin 无限互递归（实测 2.1.17 递归 197 层后
-- 以 "error in __gc metamethod (C stack overflow)" 报错）
local restoring_craft = false

-- 失败时恢复为普通手搓（抑制嵌套事件；begin_crafting 异常仅记录，不再向上抛出）
local function restart_original_crafting(player, recipe_name, craft_count)
  restoring_craft = true
  -- Factorio 对象方法是闭包绑定（不接收显式 self），pcall 只能传参数表本身
  local ok, err = pcall(player.begin_crafting, {count = craft_count, recipe = recipe_name, silent = true})
  restoring_craft = false
  if not ok then
    log(string.format("[ForGavin] InstantHandcraft 兜底 begin_crafting 失败 (%s x%d): %s",
      tostring(recipe_name), craft_count, tostring(err)))
  end
end

-- 即时手搓主函数（全局，供 control.lua 注册为 on_pre_player_crafted_item 的处理器）
-- 事件：script.on_event(defines.events.on_pre_player_crafted_item, function(event) InstantHandcraft(event) end)
-- 仅在「手搓革命 = 超级工程师(super)」档位生效，否则直接 return
-- 即时手搓主函数：档位门控后取消手搓并即时结算（供 on_pre_player_crafted_item 调用）
function InstantHandcraft(event)
  if restoring_craft then
    -- 兜底 begin_crafting 引发的嵌套 on_pre_player_crafted_item：交给原版流程处理
    return
  end

  local player = get_player(event)
  if not player or player.cheat_mode then
    return
  end

  -- ===== ForGavin 档位门控：非超级工程师档位不即时 =====
  local crafting_setting = settings.startup["crafting-revolution"]
  if not crafting_setting or crafting_setting.value ~= "super" then
    return
  end

  local recipe = event.recipe
  if not is_supported_recipe(recipe) then
    return
  end

  local queue_entry = find_queue_entry(player, recipe.name, event.queued_count)
  if not queue_entry then
    return
  end

  local craft_count = event.queued_count
  if not is_positive_integer(craft_count) then
    return
  end

  local used_basic_fallback = false
  local delta, crafted_items = build_crafting_plan(player, recipe, craft_count, event.items)
  if not delta then
    delta, crafted_items = build_basic_crafting_delta(recipe, craft_count, event.items)
    if not delta then
      return
    end
    used_basic_fallback = true
  end

  player.cancel_crafting({index = queue_entry.index, count = craft_count})

  if apply_delta(player, delta) then
    register_crafted_items(player, crafted_items)
    return
  end

  if not used_basic_fallback then
    local basic_delta, basic_crafted_items = build_basic_crafting_delta(recipe, craft_count, event.items)
    if basic_delta and apply_delta(player, basic_delta) then
      register_crafted_items(player, basic_crafted_items)
      return
    end
  end

  restart_original_crafting(player, recipe.name, craft_count)
end
