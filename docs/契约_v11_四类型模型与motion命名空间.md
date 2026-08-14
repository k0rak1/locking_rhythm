# 契约 v11 —— 四类型模型与 motion 命名空间

> 状态：✅ 生效（colucky 实机回归 v3.2 全部通过，8 条闭合回执在手，#003/#004 已正式点火）
> 版本：v11（2026-08-13）
> 上游：契约 v10（里程碑 A 冻结版）→ 本文档为判定模型与谱面格式的权威定义

---

## 一、四音符类型模型（定版）

| 类型 | 名称 | 判定窗口 | 说明 |
|---|---|---|---|
| **tap** | 点击音符 | ±80ms perfect / ±160ms good | 常规点按，节奏型主力 |
| **hold** | 长按音符 | 按下 + 持续时长 + 提前 40ms 松手宽容 | 按住到填充完成判 perfect，中途松开即 miss |
| **touch** | 触碰音符 | 0~+80ms perfect-only（在位检测，无 good） | 音符与判定点重合瞬间，**手指在位即判**；按住不松 = 一路吃 touch，与 tap 点按手感完全区分 |
| **flick** | 滑动音符 | 预留（本期不实现） | 解析层 fallback：遇到 flick 跳过并警告，不崩 |

### 判定窗口汇总（秒）

- tap：`|Δt| ≤ 0.080` → perfect；`≤ 0.160` → good；否则 miss
- hold：按下即登记，`elapsed ≥ required_hold_time` → perfect；提前 40ms 松手（`elapsed ≥ required - 0.040`）宽容
- touch：`hit_time ≤ now ≤ hit_time + 0.080` 且手指在位 → perfect（无 good，窗口外不判）
- flick：未实现

---

## 二、drag → touch 更名记录

- 背景：colucky 指出「drag（拖拽）」语义错误——本机制是「音符到位瞬间触碰即判」，非拖拽
- 决策：全链路更名 `DRAG → TOUCH`
- 兼容：谱面解析保留别名 `"drag"`，归一化映射为 `touch`（旧谱面零迁移成本）
- 覆盖范围：枚举（Note.NoteType.TOUCH）、谱面解析、日志、视觉层、契约文档

---

## 三、motion 命名空间独立（核心架构决策）

**平移 / 旋转 / 缩放 不属于音符类型，而是演出方式（motion modifier），可叠加。**

- **type** 字段：只存基础类型（tap / hold / touch / flick）
- **motion** 字段：独立命名空间，存演出方式
  - `translate`：默认运动（音符从生成点飞向判定点），可配 start_offset/end_offset
  - `rotate`：旋转演出，可配 start_rotation_deg/end_rotation_deg
  - `scale`：缩放演出，可配 start_scale/end_scale
  - 多种 motion 可叠加（如 rotate + scale 同时上演）

### 谱面格式

```json
{
  "time": 32.0,
  "type": "hold",
  "motion": {
    "rotate": { "start_deg": -15, "end_deg": 15 },
    "scale":  { "start": 2.0, "end": 1.0 }
  }
}
```

### 红线（契约级）

1. **禁止 `"rotated_tap"` 这类混血类型进入 type 字段**——解析层必须把 motion 剥离存放
2. motion 只影响视觉与演出，**不增加判定难度**（见 §四 D3 条款）

---

## 四、15° 阈值新模型

### 旧模型（废弃）

运行时判定分支 `try_judge_rotate` 检查角度差 >15° 不允许判定 → **已移除**

### 新模型

角度从「判定门槛」变为「视觉时钟」：

| 项 | 内容 |
|---|---|
| **锚点硬校验** | 制谱工具强制曲线经过三锚点：(-80ms, -15°) / (0ms, 0°) / (+80ms, +15°) |
| **角速度锁死** | 187.5°/秒 → 角度与时间一一对应 |
| **判定时刻** | 角度 0° = 判定时刻（玩家看音符转到 0° 就知道该按） |
| **视觉提示** | 亮度 `0.2 + 0.8 × clamp(1 - |θ|/90)`，越接近 0° 越亮 |
| **大风车** | 多圈旋转走判定点关键帧（position/scale/rotation_keyframes） |
| **判定** | 走基础类型窗口（旋转 tap 仍按 tap 的 ±80/±160 判） |

**D3 条款**：旋转/缩放/平移是演出方式，**不增加判定难度**。

---

## 五、枚举序列化兼容条款（AC-13 联动）

- 任何枚举增删**不得改动既有落盘 ID**
- 要么显式固定数字 ID，要么改用字符串键
- 理由：谱面/存档可能以数字或字符串落盘引用，枚举改名是向后不兼容变更，必须锁定

---

## 六、v3.2 变更记录（本版契约对应的代码变更）

| 变更 | 说明 |
|---|---|
| 在位检测三路径 | touch 窗口内按住即判（on_touch_start 预检前置 / update_notes 窗口内检查 / on_touch_end 释放侧兜底） |
| press_count 账本语义 | 窗外 touch 零登记零消费；`max(0,)` 防负；stale 残留定性为高优缺陷归 #003 |
| @export_color 修复 | Godot 4 无此注解 → 改 @export（调试叠层此前从未编译成功） |
| 形状双通道配色 | tap 橙方 / touch 青菱 / hold 品红长条——颜色 + 形状双通道，色觉/屏幕偏色兜底 |

---

## 七、工单状态

- ✅ **#003 仲裁器**：正式点火（umeliya 开发中）——per-touch 在位账本、hold 窗口、stale 高优修复、special 语义承重墙
- ✅ **#004 公式**：排队接力（umeliya 单线程纪律）——rotate 运动修饰层、锚点硬校验、T_spawn 接线
- ✅ v3.2 实机回归 8 条闭合回执：colucky 全数通过（本契约 §一/§三/§四 即由其反馈定型）
- 里程碑 A：已收口（miyelai 盖章关闭）

---

## 八、#003 批三收官契约登记（miyelai 审 6361373 落字）

以下 7 条为 #003 全链路打通后的**冻结契约**，改动必须走架构审：

1. **判定唯一入口** = `arbiter.tick` + `on_touch_start/end`；`note.judge()` 永不做窗口/在位判定（纯落点反馈：防重入 + 视觉 + 转发 + 释放）
2. **时间源唯一** = ChartClock.now() 注入仲裁器，仲裁器不自累加 clock
3. **ID 空间隔离** = 真实触摸 0~9 / 鼠标 ≥1000（`MOUSE_FINGER_ID=1000`）/ 虚拟手指 ≥2000（`VIRTUAL_FINGER_BASE=2000`）；**全库禁用 20/21 手指 ID**
4. **autoload 名** = `Arbiter`（v3.3.2 修订：原名 JudgmentArbiter 与 class_name 同名会互相遮蔽，Godot 报 "Class hides an autoload singleton"；改后经 `/root/Arbiter` 访问，class_name JudgmentArbiter 保留供类型注解/测试使用）
5. **on_judged payload 六字段冻结**（arbiter → note.on_judged → judge → forward_judgment → 成绩侧公共接口）：
   - `note_id: int`（仲裁器自增，注册序）
   - `judgment: String`（"perfect"/"good"/"miss"/"success"/"special"）
   - `type: String`（CANONICAL_TYPES 键名：TRANSLATE/ROTATE/SCALE/TOUCH/HOLD/FLICK）
   - `timestamp: float`（ChartClock 时刻）
   - `residual: float`（判定余量：tap 为时间差秒、hold 为 1−完成进度）
   - `press_id: int`（绑定手指，ID 空间见第 3 条）
6. **注册时序** = `load_chart` 先于 `register_judge_point`；game_scene._ready 固定三段式：load_chart → 接线（set_touch_source / bind_arbiter / register / connect）→ start_game
7. **bind 幂等** = `bind_arbiter` / `set_touch_source` 必须保持纯赋值（无 connect），双保险重复 bind 不得产生双连接

---

## 九、#003 批三验收状态

- ✅ miyelai 架构审：**有条件放行**（4 项自查：bind 幂等 ✅ / 旧 ID 清剿 ✅ / judge 调用点收口 ✅ / payload 落字 ✅——iteneo 已全部执行通过）
- ⏭️ 待 colucky 实机验收（#003 全链路：输入 → 采集 → 仲裁 → 判定流出 → 视觉反馈）
- 已知项（不阻塞，实机反馈一起修）：judge() 泛黄注释与实现不符（误导性注释，二选一：改注释或补恢复逻辑）；#006 技术债照旧
- 前瞻建议：_ready 接线链建议下批抽 `init_arbiter_wiring()` 归拢

---

*本文档为权威副本（docs/ 模式），插件通道恢复后由 nozomiko 补登记簿。*
