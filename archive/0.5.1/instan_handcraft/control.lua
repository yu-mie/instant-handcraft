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

local function is_positive_integer(value)
  return type(value) == "number" and value > 0 and value == math.floor(value)
end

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

local function add_item_count(contents, name, count)
  if not name or not is_positive_integer(count) then
    return
  end

  contents[name] = (contents[name] or 0) + count
end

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

local function add_delta(delta, item_name, count)
  if count == 0 then
    return
  end

  delta[item_name] = (delta[item_name] or 0) + count
  if delta[item_name] == 0 then
    delta[item_name] = nil
  end
end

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

local function restore_removed_items(player, removed_items)
  for _, stack in ipairs(removed_items) do
    if stack.count > 0 then
      player.insert(stack)
    end
  end
end

local COMPLETED_ITEM_DELIVERY_INTERVAL = 30
local COMPLETED_ITEM_DELIVERY_BATCH_SIZE = 8

local function get_completed_item_queues()
  storage.instant_handcraft_completed_items = storage.instant_handcraft_completed_items or {}
  return storage.instant_handcraft_completed_items
end

local function get_completed_item_delivery_requests()
  storage.instant_handcraft_completed_item_delivery_requests = storage.instant_handcraft_completed_item_delivery_requests or {}
  return storage.instant_handcraft_completed_item_delivery_requests
end

local function get_completed_item_delivery_guards()
  storage.instant_handcraft_completed_item_delivery_guards = storage.instant_handcraft_completed_item_delivery_guards or {}
  return storage.instant_handcraft_completed_item_delivery_guards
end

local function get_completed_item_alert_states()
  storage.instant_handcraft_completed_item_alert_states = storage.instant_handcraft_completed_item_alert_states or {}
  return storage.instant_handcraft_completed_item_alert_states
end

local function get_first_completed_item_name(queue)
  if not queue then
    return nil
  end

  for name, count in pairs(queue) do
    if is_positive_integer(count) then
      return name
    end
  end

  return nil
end

local function show_completed_items_alert(player)
  if not player or not player.valid then
    return
  end

  local queues = get_completed_item_queues()
  local queue = queues[player.index]
  if not queue or next(queue) == nil then
    return
  end

  local alert_states = get_completed_item_alert_states()
  if alert_states[player.index] then
    return
  end

  local item_name = get_first_completed_item_name(queue)
  if not item_name then
    return
  end

  local target = player.character
  if not target or not target.valid then
    return
  end

  local ok, err = pcall(player.add_custom_alert,
    target,
    {type = "item", name = item_name},
    {"instant-handcraft.completed-items-waiting"},
    false
  )
  if ok then
    alert_states[player.index] = true
  else
    log(string.format("[InstantHandcraft] add_custom_alert failed for %s: %s",
      tostring(item_name), tostring(err)))
  end
end

local function enqueue_completed_items(player, items)
  if not player or not player.valid or not items or next(items) == nil then
    return
  end

  local queues = get_completed_item_queues()
  local queue = queues[player.index]
  if not queue then
    queue = {}
    queues[player.index] = queue
  end

  local queued_any = false
  for _, stack in ipairs(items) do
    if stack.name and is_positive_integer(stack.count) then
      queue[stack.name] = (queue[stack.name] or 0) + stack.count
      queued_any = true
    end
  end

  if queued_any then
    show_completed_items_alert(player)
  end
end

local get_insertable_item_count

local function try_deliver_completed_items(player)
  if not player or not player.valid then
    return
  end

  local queues = get_completed_item_queues()
  local queue = queues[player.index]
  if not queue then
    return false, false
  end

  local delivery_guards = get_completed_item_delivery_guards()
  delivery_guards[player.index] = true

  local checked_items = 0
  local delivered_any = false
  for name, count in pairs(queue) do
    if checked_items >= COMPLETED_ITEM_DELIVERY_BATCH_SIZE then
      break
    end

    checked_items = checked_items + 1
    if is_positive_integer(count) then
      local insertable = get_insertable_item_count(player, {name = name, count = count})
      local inserted = 0
      if insertable > 0 then
        inserted = player.insert({name = name, count = insertable})
      end

      if inserted >= count then
        queue[name] = nil
      elseif inserted > 0 then
        queue[name] = count - inserted
      end

      if inserted > 0 then
        delivered_any = true
      end
    else
      queue[name] = nil
    end
  end

  if next(queue) == nil then
    queues[player.index] = nil
    get_completed_item_alert_states()[player.index] = nil
  end

  delivery_guards[player.index] = nil
  return delivered_any, queues[player.index] ~= nil
end

get_insertable_item_count = function(player, stack)
  if not stack or not stack.name or not is_positive_integer(stack.count) then
    return 0
  end

  if player.can_insert(stack) then
    return stack.count
  end

  local low = 0
  local high = stack.count
  while low < high do
    local mid = math.floor((low + high + 1) / 2)
    if player.can_insert({name = stack.name, count = mid}) then
      low = mid
    else
      high = mid - 1
    end
  end

  return low
end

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
  local delivery_guards = get_completed_item_delivery_guards()
  delivery_guards[player.index] = true

  for _, stack in ipairs(removals) do
    local removed = player.remove_item(stack)
    if removed ~= stack.count then
      restore_removed_items(player, removed_items)
      if removed > 0 then
        player.insert({name = stack.name, count = removed})
      end
      delivery_guards[player.index] = nil
      return false
    end
    removed_items[#removed_items + 1] = stack
  end

  local overflow_items = {}
  for _, stack in ipairs(insertions) do
    local insertable = get_insertable_item_count(player, stack)
    local inserted = 0

    if insertable > 0 then
      inserted = player.insert({name = stack.name, count = insertable})
    end

    local overflow = stack.count - inserted
    if overflow > 0 then
      overflow_items[#overflow_items + 1] = {name = stack.name, count = overflow}
    end
  end

  delivery_guards[player.index] = nil
  enqueue_completed_items(player, overflow_items)
  return true
end

local restoring_craft = false

local function restart_original_crafting(player, recipe_name, craft_count)
  restoring_craft = true
  local ok, err = pcall(player.begin_crafting, {count = craft_count, recipe = recipe_name, silent = true})
  restoring_craft = false
  if not ok then
    log(string.format("[InstantHandcraft] begin_crafting failed (%s x%d): %s",
      tostring(recipe_name), craft_count, tostring(err)))
  end
end

local function handle_pre_player_crafted_item(event)
  if restoring_craft then
    return
  end

  local player = get_player(event)
  if not player or player.cheat_mode then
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

script.on_event(defines.events.on_pre_player_crafted_item, handle_pre_player_crafted_item)

script.on_event(defines.events.on_player_main_inventory_changed, function(event)
  local player = get_player(event)
  if not player then
    return
  end

  if get_completed_item_delivery_guards()[player.index] then
    return
  end

  if get_completed_item_queues()[player.index] then
    get_completed_item_delivery_requests()[player.index] = true
  end
end)

script.on_event(defines.events.on_tick, function(event)
  if event.tick % COMPLETED_ITEM_DELIVERY_INTERVAL ~= 0 then
    return
  end

  local delivery_requests = get_completed_item_delivery_requests()
  if next(delivery_requests) == nil then
    return
  end

  for player_index, _ in pairs(delivery_requests) do
    delivery_requests[player_index] = nil
    local player = game.get_player(player_index)
    if player and player.valid then
      local delivered_any, has_remaining = try_deliver_completed_items(player)
      if delivered_any and has_remaining then
        delivery_requests[player_index] = true
      end
    else
      delivery_requests[player_index] = nil
      get_completed_item_queues()[player_index] = nil
    end
  end
end)

script.on_event(defines.events.on_player_joined_game, function(event)
  local player = get_player(event)
  show_completed_items_alert(player)
end)

script.on_event(defines.events.on_player_removed, function(event)
  get_completed_item_queues()[event.player_index] = nil
  get_completed_item_delivery_requests()[event.player_index] = nil
  get_completed_item_delivery_guards()[event.player_index] = nil
  get_completed_item_alert_states()[event.player_index] = nil
end)

script.on_configuration_changed(function()
  storage.instant_handcraft_completed_item_alert_states = {}
  for _, player in pairs(game.players) do
    show_completed_items_alert(player)
  end
end)
