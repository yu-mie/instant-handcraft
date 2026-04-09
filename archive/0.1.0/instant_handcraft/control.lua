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

  if (product.amount_min and product.amount_max and product.amount_min ~= product.amount_max) then
    return false
  end

  for _, ingredient in ipairs(recipe.ingredients) do
    if ingredient.type ~= "item" then
      return false
    end
  end

  return true
end

local function snapshot_inventory(inventory)
  local items = {}
  if not inventory or not inventory.valid then
    return items
  end

  local merged = {}

  for i = 1, #inventory do
    local stack = inventory[i]
    if stack and stack.valid_for_read and stack.name and stack.count > 0 then
      merged[stack.name] = (merged[stack.name] or 0) + stack.count
    end
  end

  if next(merged) == nil then
    for key, value in pairs(inventory.get_contents()) do
      local name = nil
      local count = nil

      if type(key) == "string" and type(value) == "number" then
        name = key
        count = value
      elseif type(key) == "number" and type(value) == "table" then
        name = value.name
        count = value.count
      elseif type(value) == "table" then
        name = value.name
        count = value.count
      end

      if name and type(count) == "number" and count > 0 then
        merged[name] = (merged[name] or 0) + count
      end
    end
  end

  for name, count in pairs(merged) do
    items[#items + 1] = {name = name, count = count}
  end

  return items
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

local function product_count(product, craft_count)
  if product.amount then
    return product.amount * craft_count
  end

  if product.amount_min and product.amount_max and product.amount_min == product.amount_max then
    return product.amount_min * craft_count
  end

  return nil
end

local function can_insert_product(player, product_name, count)
  return player.can_insert({name = product_name, count = count})
end

local function remove_items(player, items)
  for _, stack in ipairs(items) do
    local removed = player.remove_item(stack)
    if removed ~= stack.count then
      return false, stack, removed
    end
  end

  return true
end

local function refund_items(player, items)
  for _, stack in ipairs(items) do
    player.insert(stack)
  end
end

local function handle_pre_player_crafted_item(event)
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

  local consumed_items = snapshot_inventory(event.items)
  if #consumed_items == 0 then
    return
  end

  local product = recipe.products[1]
  local total_product_count = product_count(product, event.queued_count)
  if not total_product_count or total_product_count <= 0 then
    return
  end

  if total_product_count ~= math.floor(total_product_count) then
    return
  end

  if not can_insert_product(player, product.name, total_product_count) then
    return
  end

  player.cancel_crafting({index = queue_entry.index, count = event.queued_count})

  local removed_ok = remove_items(player, consumed_items)
  if not removed_ok then
    player.begin_crafting({count = event.queued_count, recipe = recipe.name, silent = true})
    return
  end

  local inserted = player.insert({name = product.name, count = total_product_count})
  if inserted ~= total_product_count then
    refund_items(player, consumed_items)
    if inserted > 0 then
      player.remove_item({name = product.name, count = inserted})
    end
    player.begin_crafting({count = event.queued_count, recipe = recipe.name, silent = true})
  end
end

script.on_event(defines.events.on_pre_player_crafted_item, handle_pre_player_crafted_item)
