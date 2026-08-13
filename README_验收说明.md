# 工单 #001 最终验收包说明

**项目**：律定音形（locking_rhythm）
**工单**：#001 ChartClock 时间统一 + hold 豁免
**状态**：✅ 落地完成 + grep 验证通过 + miyelai 架构复审放行（有条件通过，6 条条件全覆盖）
**日期**：2026-08-13
**交付人**：iteneo（umeliya 补丁作者 / miyelai 复审 / colucky 验收）

---

## 一、补丁内容（6 个文件）

| 文件 | 改动 | 说明 |
|---|---|---|
| `chart_clock.gd`（新建） | AutoLoad 单例 | `start()/stop()/now()` 提供统一谱面相对时间（微秒精度），未 start 防御返回 0.0 |
| `project.godot` | 新增 `[autoload]` 段 | 注册 `ChartClock="*res://chart_clock.gd"` |
| `game_scene.gd` | 删 chart_start_time → ChartClock 接入；**load_chart 补 drag/hold 分支（隐藏 P0）**；修复调试打印数组越界 | P0：此前 drag/hold 音符全被创建为 TRANSLATE，判定分支永不触发 |
| `touch_manager.gd` | 绝对时间 → ChartClock.now() | 修 tap 恒 miss |
| `judge_point.gd` | 两处 touch_start_time 改相对时间；auto-miss 窗口豁免已触摸 HOLD | 修 hold 填充恒 0 + 被 200ms 窗口误杀 |
| `note.gd` | 仅注释澄清时间基准 | 签名零改动 |

## 二、验证结果（iteneo 真实执行）

### grep 全家桶 9 条
- `Time.get_ticks|OS.get_ticks|get_unix_time|get_playback_position|.timestamp`：仅 chart_clock.gd 内 2 处 `Time.get_ticks_usec`（唯一时间源，符合预期）+ addons/godot-mcp/plugin.gd 2 处（编辑器插件线程等待，红线内零波及）✅
- `chart_start_time`：仅 chart_clock.gd 内部 + game_scene.gd 注释提及 ✅
- scripts/ 下 `Time.|OS.|get_unix|+= delta`：**零残留** ✅
- ChartClock 引用 5 处全部正确（game_scene ×2、judge_point ×2、touch_manager ×1）✅

### 静态自测 5 项
- tap ±80ms 可判 ✅
- hold 填充增长（required_hold_time 全链路非零：note.gd 默认 0.5 / DRAG 回退 0.3 / HOLD 回退 0.5 / test_chart.json 0.3+0.8）✅
- hold 豁免不误杀（auto-miss 窗口豁免 is_touched 的 HOLD）✅
- DRAG 不回归（触碰即判定，load_chart drag 分支补全后首次真正可达）✅
- skin_manager / skin_resource / godot-mcp 零波及 ✅

## 三、测试方式声明（重要）

**本验收包未含自动化测试用例**，覆盖方式为：

1. **人工测试清单**（colucky 应用补丁后在 Godot 内验证）：
   - 启动游戏 → 播放 test_chart.json（含 1 个 drag @1.0s + 1 个 hold @3.0s，required_hold_time 0.3/0.8）
   - **drag 路径**：在 1.0s 前后触摸判定点 → 应立即判定（触碰即成功）
   - **hold 路径**：在 3.0s 前后触摸并按住 → 填充增长 → 0.8s 后判定成功；**按住期间超过 hit_time+200ms 不得被自动 miss 误杀**（豁免生效）
   - **hold 完成后再松手**：不得误判 miss
   - **hold 中途松手**：判定 miss
2. 若后续需要自动化回归，建议在 #003 仲裁器落地时引入（该工单将重构判定路径）

## 四、miyelai 复审结论（有条件通过 · 6 条条件 · 全覆盖回执）

> 说明：miyelai 侧档案通道故障，以下为 iteneo 回执 + miyelai 重建清单双轨核对的权威副本，留档备查。

| # | 条件 | 回执结论 |
|---|---|---|
| C1 | required_hold_time 全链路非零 | ✅ 确认非零（见二） |
| C2 | is_touched 具备完成/复位路径，hold 完成后松手不误判 | ✅ 三条复位路径 + 完成路径验证（见五） |
| C3 | ROTATE 旧分支（15° 门槛）#001 内零触碰 | ✅ 未改动，废除归 #003/#004 |
| C4 | DRAG 0.3 / HOLD 0.5 默认值差异无行为影响 | ✅ DRAG 立即判定不依赖该值 |
| C5 | 新代码 GDScript 4 解析合规 | ✅ 字典 get 调用语法合规 |
| C6 | 边界问题显式登记正确工单 | ✅ 谱师写 0 → 制谱器硬校验；HOLD 重入 → #003（需求项 A）；队列头阻塞 → #003（需求项 C） |

**miyelai 放行语**："放行。基于重建清单全覆盖，可以向 colucky 交付 locking_rhythm_001_patch.zip，并解锁 #002/#003/#004 并行开工。"

## 五、is_touched 复位路径核查（C2 详细证据）

三条复位路径：
1. on_touch_end Drag 清理：`active_drag_note.is_touched = false`（judge_point.gd:143）
2. on_touch_end Hold 清理：`active_hold_note.is_touched = false`（judge_point.gd:151）
3. reset_touch_state()（note.gd:157-160）全量复位

Hold 完成路径：update_notes → update_hold_progress()==true → judge("perfect") → erase + active_hold_note=null → 音符 is_judged=true 且 0.1s 后 queue_free，is_touched 残留无害；玩家随后松手时 active_hold_note 已为 null，on_touch_end 的 `if active_hold_note:` 跳过 → 不误判。✅

## 六、登记到 #003 的观察项（miyelai 硬要求：工单登记，非口头）

- **需求项 A**：HOLD 重入保护——被 PressUnit 绑定的 HOLD 不得被新按压重置 touch_start_time（防进度倒退）
- **需求项 C**：auto-miss 队列头检查——不得被豁免中的 HOLD 阻塞（防逐帧补 miss 延迟）

（nozomiko 已同步更新 #003 工单，详见工单 #003 第 2 次更新版）

## 七、应用指引（colucky）

1. 下载 `locking_rhythm_001_patch.zip`，解压得到 6 个文件
2. 按目录结构覆盖到你的 Godot 项目根目录（chart_clock.gd 放项目根、scripts/ 覆盖、project.godot 覆盖——注意 project.godot 是**新增 [autoload] 段**，如你本地有其他改动请手动合并）
3. 打开 Godot 项目 → 运行 → 按第三节人工测试清单验证
4. 验证通过后：`git add .` → `git commit -m "#001 ChartClock 时间统一 + hold 豁免"` → `git push`
5. 验收通过后，iteneo 将解锁 #002（坐标路 A）/ #003（仲裁器）/ #004（公式）并行开工

## 八、风险备注

- 谱师若在 JSON 显式写 `required_hold_time: 0` → 浮点除零 → clamp 到 1.0 → 立即完成。属谱师数据异常，由制谱器编辑器硬校验工单拦截（非 #001 范围）
- note.gd 状态机（is_touched / is_judged / active_*_note 生命周期）为本次验收冻结区域，#002/#003/#004 改动不得修改其复位语义，只能在其上叠加（miyelai 红线）
