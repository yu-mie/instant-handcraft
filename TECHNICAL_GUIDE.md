# Instant Handcraft 技术维护文档

本文档用于后续让 AI 或开发者快速理解本模组的结构、版本规则、核心逻辑和维护注意事项。修改本模组前，建议先阅读本文档，再读取目标版本的 `control.lua`、`info.json`、`changelog.txt` 和 locale 文件。

## 项目目标

Instant Handcraft 的目标是让玩家在角色背包的原版手工制作界面点击配方后，符合条件的手工制作可以立即完成。

模组不新增机器、物品或科技，不改变玩家入口，也不免费生成物品。玩家仍然需要已解锁配方、可手工制作权限和足够材料。模组只是在事件中接管符合条件的手搓请求，取消原版等待队列，然后由脚本立即扣料、计算产物并发放。

## 版本约定

本项目按发布通道成对维护：`0.X.0` 是正式版（stable），`0.X.1` 是对应的测试版（experimental）。

1. `0.X.0` 是 Factorio 正式版（stable 通道）的模组版本。
2. `0.X.1` 是 Factorio 测试版（experimental 通道）的模组版本。
3. 同一个 `X` 下，`.0` 和 `.1` 功能保持一致，只允许版本号、`dependencies` 依赖范围和 `changelog.txt` 存在差异。
4. 当前对应关系：正式版 Factorio 2.1.25 / 模组 0.6.0；测试版 Factorio 2.1.28+ / 模组 0.6.1。
5. 目录名使用发布通道（`stable/`、`experimental/`），不要再用 Factorio 版本号（如 2.0、2.1）命名目录。

对应的 `info.json` 规则：

```json
// 0.X.0（正式版）
{
  "version": "0.X.0",
  "factorio_version": "2.1",
  "dependencies": ["base >= 2.1.25"]
}
```

```json
// 0.X.1（测试版）
{
  "version": "0.X.1",
  "factorio_version": "2.1",
  "dependencies": ["base >= 2.1.28"]
}
```

说明：Factorio 2.0 系列（`base < 2.1`、`LuaRecipe.category` API）已停止维护，最后版本为 0.5.0，归档在 `archive/0.5.0/`。

## 当前目录结构

仓库与本地目录使用同一套结构：

```text
instant_handcraft/
├─ stable/
│  └─ instan_handcraft/        # 正式版源码（当前 0.6.0，对应 Factorio 2.1.25）
│     ├─ control.lua
│     ├─ info.json
│     ├─ changelog.txt
│     ├─ LICENSE
│     ├─ thumbnail.png
│     └─ locale/
│        ├─ en/locale.cfg
│        └─ zh-CN/locale.cfg
├─ experimental/
│  └─ instan_handcraft/        # 测试版源码（当前 0.6.1，对应 Factorio 2.1.28+，结构同上）
├─ archive/                    # 历史版本源码（0.1.0 ~ 0.5.1）
│  ├─ 0.1.0/instant_handcraft/
│  ├─ 0.2.0/instan_handcraft/
│  ├─ 0.3.0/instan_handcraft/
│  ├─ 0.4.0/instan_handcraft/
│  ├─ 0.4.1/instan_handcraft/
│  ├─ 0.5.0/instan_handcraft/  # 最后的 Factorio 2.0 适配版本
│  └─ 0.5.1/instan_handcraft/  # 旧的 Factorio 2.1 版本
├─ MOD_INFO.md
├─ TECHNICAL_GUIDE.md
├─ README.md
└─ .gitignore
```

注意：模组内部目录名当前是 `instan_handcraft`（0.1.0 为 `instant_handcraft`），不是 `instant_handcraft`。这是已发布包一直使用的目录名，打包时要保持现有目录名，否则可能改变已发布包结构。

## GitHub 发布约定

- 远程仓库：`https://github.com/yu-mie/instant-handcraft`，默认分支 `main`。
- 每个版本提交一次 commit 并打 tag（`v0.6.0`、`v0.6.1`……，tag 名与 `info.json` 的 `version` 一致，前缀 `v`）。
- zip 发布包不入库（`.gitignore` 忽略 `*.zip`），作为对应 tag 的 GitHub Release 附件上传，文件名 `instant_handcraft_<version>.zip`。
- 正式版 Release 不勾选 prerelease；测试版 Release 勾选 prerelease（预发布）。
- 已归档的历史版本（0.1.0 ~ 0.5.1）也各自保留对应 tag 的 Release，并附上 `instant_handcraft_<version>.zip`（由 `archive/<version>/` 源码打包）。
- 当前版本的源码直接放在 `stable/instan_handcraft/` 与 `experimental/instan_handcraft/`，迭代时原地更新；更早版本由 `archive/` 与 git 历史保留。

## 配方分类 API（历史差异）

当前两个通道都面向 Factorio 2.1，统一使用 `LuaRecipe.has_category(category)`：

```lua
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
```

历史：Factorio 2.0 使用 `LuaRecipe.category`（`categories[recipe.category] == true`）。Factorio 2.1.7 移除了 `LuaRecipe::category`，改用 `LuaRecipe::categories` / `has_category(category)`。已归档的 0.5.0 是最后的 2.0 版本，不要把它改成当前 API；也不要把当前的 `has_category` 改回 `recipe.category`。

## 核心事件

模组主要接管以下事件：

```lua
script.on_event(defines.events.on_pre_player_crafted_item, handle_pre_player_crafted_item)
```

该事件在玩家发起手工制作、原版制作队列建立前后相关阶段触发。当前逻辑会：

1. 获取玩家。
2. 跳过作弊模式玩家。
3. 校验配方是否属于支持范围。
4. 查找当前制作队列中的对应项。
5. 根据玩家背包和事件提供的已移除材料，构建即时制作计划。
6. 取消原版制作队列项。
7. 应用物品增减。
8. 注册制作统计，用于 craft-item 科技触发条件。
9. 如果背包放不下部分产物，将无法放入的已完成物品保存到待领取队列。

## 支持的配方范围

当前版本只接管稳定、可预测的手工配方：

1. 所有原料都是 item。
2. 产物是单一 item。
3. 产物数量固定。
4. 不包含概率产物。
5. 不包含随机数量范围。
6. 玩家角色可手工制作该配方分类。
7. 玩家有足够材料。

不支持或应跳过的情况：

1. 流体原料。
2. 流体产物。
3. 多产物配方。
4. 概率产物。
5. 随机数量产物。
6. 大型模组提供的非常规复杂配方，如果无法稳定推导，应跳过接管。

跳过接管比强行接管更安全。遇到无法证明稳定的情况，应让 Factorio 原版制作逻辑继续处理。

## 即时制作计划

`build_crafting_plan(player, recipe, craft_count, removed_items)` 会尝试构建完整递归制作计划。

它会从玩家当前背包和 `event.items` 中计算可用物品，然后递归解析原料需求。如果某个原料可以由已解锁且可手工制作的配方制作，模组会把中间制作也计入计划。

计划结果是：

```lua
delta = {
  ["iron-plate"] = -2,
  ["iron-gear-wheel"] = 1
}

crafted_items = {
  ["iron-gear-wheel"] = 1
}
```

`delta` 表示最终需要对玩家背包或待领取队列应用的物品净变化。负数是要扣除的材料，正数是已经制作完成的物品。

如果完整递归计划失败，会回退到 `build_basic_crafting_delta(recipe, craft_count, removed_items)`。基础计划只处理当前配方本身，不递归制作缺失中间材料。

## 背包空间不足处理

0.5.0/0.5.1 修复了背包已满或产物数量超过背包剩余容量时的崩溃风险。

关键原则：

1. 扣材料失败时才回滚并恢复原版制作。
2. 产物放不下不是制作失败。
3. 已经制作完成但无法放入背包的物品必须保留。
4. 保留对象包括最终成品，也包括递归制作中多出来的中间产物。
5. 不要把放不下的部分重新转换成“制作任务”交回 `begin_crafting`。

当前实现使用 `storage.instant_handcraft_completed_items` 保存每个玩家的待领取物品：

```lua
storage.instant_handcraft_completed_items[player.index] = {
  ["iron-gear-wheel"] = 10,
  ["copper-cable"] = 20
}
```

发放时，先用 `player.can_insert` 检测可放入数量。为了避免对超出容量的大数量直接 `insert`，当前使用二分查找得到最多可安全放入数量，再调用 `player.insert`。

## 被动返还机制

待领取物品不会主动高频扫描返还。

当前机制：

1. 物品进入待领取队列时，仅记录队列并触发一次警报。
2. 监听 `defines.events.on_player_main_inventory_changed`。
3. 只有当玩家主背包变化且该玩家存在待领取队列时，才把玩家加入 `storage.instant_handcraft_completed_item_delivery_requests`。
4. `on_tick` 每 30 tick 检查一次请求表。
5. 每次每名玩家最多处理 `COMPLETED_ITEM_DELIVERY_BATCH_SIZE` 种物品，当前值为 `8`。
6. 如果返还了一部分但仍有剩余，会继续保留请求，用后续 30 tick 批次处理。
7. 如果完全放不下，则清掉本次请求，等待下一次背包变化再激活。

这样可以避免每 tick 扫描全部队列，降低性能压力。

## 警报提醒与防刷屏

当前不使用自定义 `player.gui.top` 按钮，而使用 Factorio 原版自定义警报：

```lua
player.add_custom_alert(
  player.character,
  {type = "item", name = item_name},
  {"instant-handcraft.completed-items-waiting"},
  false
)
```

警报文字来自 locale：

```text
locale/en/locale.cfg
locale/zh-CN/locale.cfg
```

防刷屏状态保存在：

```lua
storage.instant_handcraft_completed_item_alert_states[player.index] = true
```

规则：

1. 玩家待领取队列从空变为非空时，触发一次警报。
2. 只要队列没有清空，不重复触发警报。
3. 队列清空后，清除 alert state。
4. 下次再次产生待领取物品时，允许重新触发警报。

## 统计与科技触发

直接发放物品可能绕过原版制作统计，因此当前版本会调用 `register_crafted_items(player, crafted_items)`。

该逻辑会：

1. 获取当前 surface 的 item production statistics。
2. 对已制作物品调用 `statistics.on_flow(item_name, count)`。
3. 检查并解锁 `craft-item` 类型 research trigger 的科技。

修改制作逻辑时，不要遗漏 `crafted_items` 的统计更新。否则会回归早期版本中“即时制作不触发 craft-item 科技条件”的问题。

## 维护流程建议

修改正式版（对应 Factorio 正式分支，当前 2.1.25）时：

1. 先修改 `stable/instan_handcraft/`。
2. 更新 `info.json` 中版本号为 `0.X.0`。
3. 更新 `changelog.txt`。
4. 保持 `factorio_version` 为 `2.1`。
5. 保持依赖为 `base >= 2.1.25`。

同步测试版（对应 Factorio 测试分支，当前 2.1.28+）时：

1. 以 `stable/instan_handcraft/` 为基准同步到 `experimental/instan_handcraft/`。
2. 更新 `info.json` 中版本号为 `0.X.1`。
3. 保持 `factorio_version` 为 `2.1`。
4. 更新依赖为 `base >= 2.1.28`。
5. 更新 `changelog.txt`。

说明：只有当测试分支引入了新的 Factorio API 或行为变化时，才需要在两个通道的 `control.lua` 中保留差异；否则两边代码保持一致。

语法检查命令示例：

```powershell
npx --yes luaparse --quiet --file .\stable\instan_handcraft\control.lua
npx --yes luaparse --quiet --file .\experimental\instan_handcraft\control.lua
```

打包命令示例（**不要用 Windows PowerShell 5.1 的 `Compress-Archive`**：它会把 zip 内的路径写成反斜杠 `\`，Mod 门户上传会报 500，Linux/macOS 也无法加载）：

```powershell
# 用 Windows 自带的 bsdtar（Windows 10/11）：条目使用标准正斜杠
tar.exe -a -c -f .\instant_handcraft_0.6.0.zip -C .\stable instan_handcraft
tar.exe -a -c -f .\instant_handcraft_0.6.1.zip -C .\experimental instan_handcraft
```

打包后自检条目分隔符（必须全部是 `/`，不能有 `\`）：

```powershell
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [System.IO.Compression.ZipFile]::OpenRead((Join-Path (Get-Location) 'instant_handcraft_0.6.0.zip'))
$bad = @($z.Entries | Where-Object { $_.FullName -like '*\*' })
$z.Dispose()
if ($bad.Count -eq 0) { 'OK: 所有条目均使用 /' } else { "错误: $($bad.Count) 个条目使用了反斜杠" }
```

提交与发布：

1. `git add` 变更并 commit，提交信息写明版本号（如 `Instant Handcraft 0.6.2`）。
2. 打 tag：`git tag -a v0.6.2 -m "Instant Handcraft 0.6.2"`，推送：`git push && git push --tags`。
3. 在 GitHub Releases 为对应 tag 上传 `instant_handcraft_<version>.zip` 附件（zip 不进仓库）；测试版勾选 prerelease。

如果机器上没有 Factorio 可执行文件，至少应完成 Lua 语法解析、版本元数据检查和 zip 内容检查。

## 常见风险点

1. 不要在背包空间不足时把已完成物品重新变成 `begin_crafting` 任务。
2. 不要对超出容量的大数量直接调用 `player.insert`，应先用 `player.can_insert` 判断可放入数量。
3. 不要每 tick 主动扫描所有玩家和全部待领取物品。
4. 不要在待领取队列未清空时重复触发自定义警报。
5. 不要使用已被移除的 `LuaRecipe.category`；当前两个通道都使用 `recipe.has_category(category)`。
6. 不要把正式版的依赖下限写成测试版的 `base >= 2.1.28`，也不要把测试版写成 `base >= 2.1.25`。
7. 不要忘记同步更新 `changelog.txt` 和发布 zip。
8. 不要把发布通道目录改回按 Factorio 版本号命名（如 `2.0/`、`2.1/`）。
9. 不要用 Windows PowerShell 5.1 的 `Compress-Archive` 打包；它会生成反斜杠路径，上传 Mod 门户会报 500。打包后务必做上面的分隔符自检。

## 后续 AI 修改提示词建议

可以这样要求 AI：

```text
先阅读 E:\factorio-mod\instant_handcraft\TECHNICAL_GUIDE.md，然后基于对应通道目录（stable/ 正式版 或 experimental/ 测试版）修改 Instant Handcraft。注意版本规则：0.X.0 是正式版（当前对应 Factorio 2.1.25），0.X.1 是测试版（当前对应 Factorio 2.1.28+）。同一 X 的两个版本功能要保持一致，差异只应来自版本号、依赖范围和 changelog。
```
