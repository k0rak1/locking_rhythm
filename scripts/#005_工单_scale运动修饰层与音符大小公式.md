# 工单 #005：scale 运动修饰层 + 音符大小公式（说明书）

> 状态：✅ **v1.2 验收通过版（2026-08-15）——colucky 实机验收通过（27/27 全判定、0 报错、零回归）+ 反馈新需求（音符显示时间变量已加、不透明度渐显演出继续备案）+ 追加小补丁（note.visible_time 字段，行为零变化）**
> 版本：v1.0（2026-08-15，承接 #004 收官后立即立项）
> 上游契约：契约 v11.1（§三 motion 命名空间独立、§十 10.3 三种演出并列、D3 条款不增加判定难度）
> 关联：#004 rotate 工单（Q1 拍板：「音符大小公式」移出另开工单 = 本工单）

## 0. 验收记录（colucky 实机，2026-08-15 11:26）
- ✅ 谱面 Test All Patterns 加载成功，27 音符无报错
- ✅ A 组：scale 三音符（t=20 constant 2.0 / t=24 keyframes 2.5→1.0 / t=28 1.8→1.3→1.0）演出正常，判定时刻归位
- ✅ B 组：rotate 段（t=10~18）MotionBase 重构后零回归
- ✅ C 组：27/27 全判定（含双押/hold/touch）、0 崩溃、51s 干净收场
- 📝 **验收反馈（colucky）**：超级大音符「全屏红」分辨困难 → 显示时间/不透明度重要 → **已加 note.visible_time 显示时间变量（缺省回落 duration，行为零变化）**；「不透明度/渐显」演出由备案项升级为下工单候选（#006）

## 1. 设计理念（待 colucky 确认）

### 1.1 三种演出并列（契约 v11 §三 / §十 10.3）
- 平移 / 旋转 / 缩放是**并列的独立演出**，不是复合演出
- **scale = 纯缩放**：音符固定在判定点位置（不飞行、不旋转），自身大小随时间变化
- 明确排除：「边飞边缩放」（translate+scale 复合）不是 scale 语义；motion 叠加是未来能力
- 缩放只改大小，不改坐标/朝向；判定仍以基础类型窗口为准（D3：不增加判定难度）

### 1.2 判定时刻语义（colucky 2026-08-15 定案）
- **缩放 1.0（标准大小）= 判定时刻**，与 rotate「角度 0° = 判定时刻」对称
- **方向：由大变小**——音符从大尺寸逐渐缩小，给玩家「校准」音符的感觉；判定时刻归位标准大小 1.0
- **创作哲学（colucky）**：大小 > 1 给谱师无限创作可能（如「超级大」音符）；不合理处最后由「不透明度/可见度」演出属性兜底（备案项，三 motion 齐活后统一规划）

### 1.3 "音符大小公式"的定义（待确认）
- 本工单范围候选 A：scale 演出曲线（start → end 的缩放变化，即 motion.scale）
- 本工单范围候选 B：音符**基础尺寸规则**（如判定点直径比例、谱面密度自适应）——若属 B，需明确公式输入

## 2. 背景与现状

### 2.1 契约侧（v11 已定版）
- **§三 motion 命名空间**：`type` 只存基础类型；`motion` 存演出方式；scale 可配 `start_scale/end_scale`；多种 motion 可叠加（rotate + scale 同时上演）
- **红线 1**：禁混血 type（"scaled_tap" 等已入 #004 BANNED_HYBRID_TYPES 黑名单，解析层拒绝）
- **红线 2 / D3**：motion 只影响视觉演出，不增加判定难度
- **§十 10.3**：三种演出并列独立；旋转已定"纯旋转"语义，缩放类比"纯缩放"

### 2.2 代码侧现状（#004 收官基线）
- `note.gd`：已有 SCALE 枚举分支（旧实现）——`start_scale`(2.0) → `end_scale`(1.0) 简单 lerp，position=ZERO 固定判定点，scale=Vector2(均一)
- `game_scene.gd`：#004 保留旧 `"scale"` type 分支（现状保留，待本工单 motion 化）
- `note.gd` update_transform：SCALE 分支已驱动缩放；ROTATE 分支已由 #004 改为 motion_rotation 采样
- `anchor_validator.gd` / `rotation_motion.gd`：#004 新增，scale 可对称复用/扩展

### 2.3 初案线索
- colucky 早期初案提及音符大小与"显现"相关演出属性（不透明度备案项，三 motion 齐活后统一规划）；大小公式若含显现曲线联动，归备案项，本期不做

## 3. 范围

- ✅ scale 归入 motion 命名空间：新格式 `type="tap" + motion.scale`，旧 `type="scale"` 兼容迁移（对齐 #004 rotate 先例）
- ✅ 音符大小公式：start/end（constant 线性）或 keyframes（自由曲线，对齐 rotate 双模式）
- ✅ 锚点硬校验（若 Q3 定案要）：scale 版三锚点校验，对齐 rotate 的 A1/A2/A3 结构
- ❌ 不碰判定：judgment_arbiter.gd / touch_manager.gd 零改动；scale 音符仍按基础类型窗口判
- ❌ 不做可见度/不透明度显现曲线（备案项，三 motion 齐活后统一规划）
- ❌ 不改枚举序列化 ID（AC-13）
- ❌ 不做 rotate+scale 复合演出测试用例（叠加能力数据允许，本期不测，Q6 待定）

## 4. 设计要点（草案）

### 4.1 谱面格式（候选，待确认）
```
{
  "type": "tap",
  "time": 12.0,
  "motion": {
    "scale": { "start": 2.0, "end": 1.0 }
  }
}
```
- constant 模式：`{ "start": 2.0, "end": 1.0 }`——单段线性缩放
- keyframes 模式：`{ "keyframes": [ {"time": -0.5, "size": 2.0}, {"time": 0.0, "size": 1.0} ] }`——自由曲线

### 4.2 校验策略（候选 B：单硬锚点 + 自由曲线——受 colucky 创作自由论调整）
- rotate 三锚点全锁的合理性：角度有历史模型包袱（15° 阈值、角速度 187.5°/s 隐含）
- **scale 无此包袱，且 colucky 要求 start 大小自由**（>1 创作空间）→ 校验只锁**一个硬锚点**：
  - **A2（判定时刻）：size = 1.0 ± 容差**（视觉时钟核心：玩家看到音符归位标准大小 = 该按的时机）
  - A1/A3 自由：start/end 由谱师任意设定（鼓励 >1 创意），中间曲线自由（keyframes）
- 容差候选：1e-3（对齐 rotate keyframes 口径）

### 4.3 视觉时钟（待确认）
- rotate 靠"亮度公式"（角度难看清）；scale 的**大小本身就是时钟**（不用额外亮度）
- 问题：接近判定是**越来越大**（聚焦感）还是**越来越小**（归位标准大小）？——影响锚点方向与默认参数

### 4.4 校验下沉（若 Q3 要）
- 复用 AnchorValidator 结构：scale 版校验（构造性精确经过三锚点），load_chart 一次性，按音符拒绝加载

## 5. 涉及文件清单（草案）

| 文件 | 动作 |
|---|---|
| `scripts/scale_motion.gd` | 新增（ScaleMotion extends RefCounted，对齐 RotationMotion） |
| `scripts/anchor_validator.gd` | 扩展（scale 校验段，或拆分通用锚点校验） |
| `scripts/note.gd` | motion_scale 字段 + update_transform scale 段（旧 SCALE 分支并入） |
| `scripts/game_scene.gd` | _parse_note：旧 "scale" 归一化 + motion.scale 剥离 + 校验下沉 |
| `charts/test_chart.json` | 数个音符改 scale（Q5 定） |

## 6. 测试条目（Q5 待定）

- 候选：t=20/24/28 三个单押改 scale（与 #004 旋转段错开段落），constant/keyframes 混合
- 或 t=2~8 平移段后接 scale 段，按小节整段覆盖

## 7. 决策记录（colucky 拍板，2026-08-15 待确认）

| # | 问题 | 候选/推荐 | 状态 |
|---|---|---|---|
| Q1 | 范围 | 仅 scale 演出 + 音符大小公式；显现曲线归备案 | ✅ 定案 |
| Q2 | scale 判定时刻语义 | 缩放 1.0（标准大小）= 判定时刻（对齐 rotate 0°；随 Q7 定案） | ✅ 定案 |
| Q3 | 锚点硬校验 | **单硬锚点**：判定时刻 size=1.0 ± 容差；start/end 自由（创作空间，>1 创意） | ✅ 定案 |
| Q4 | 模式 | constant（start/end）+ keyframes 双模式（对齐 rotate） | ✅ 定案 |
| Q5 | 测试条目 | t=20/24/28 单押改 scale（constant/keyframes 混合） | ✅ 定案 |
| Q6 | 组合测试 | scale+rotate 叠加本期不测（数据允许）；hold+scale 同理 | ✅ 定案 |
| Q7 | 视觉时钟方向 | **由大变小**：start 大 → 判定时刻归位 1.0（「校准」感 + 大小>1 创作空间；不透明度兜底） | ✅ 定案 |
