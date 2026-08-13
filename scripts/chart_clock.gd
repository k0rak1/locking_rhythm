# ============================================
# chart_clock.gd (AutoLoad 单例) —— 工单 #001
# 功能：全项目唯一时间源，统一谱面相对时间
# 说明：解决音游最常见的"相对时间 vs 绝对时间"
#       判定错乱问题（tap 恒 miss / hold 永不完成）
# 接口：start() 开始 / stop() 停止 / now() 获取当前谱面时间（秒）
# ============================================

extends Node

# 谱面起始时刻（系统绝对时间，微秒）
var chart_start_time: int = 0

# 是否已启动
var is_running: bool = false


# 开始计时：记录起始时刻
func start():
	chart_start_time = Time.get_ticks_usec()
	is_running = true


# 停止计时
func stop():
	is_running = false


# 获取当前谱面相对时间（秒，浮点）
# 未 start 时防御性返回 0，避免 NaN 传播
func now() -> float:
	if not is_running:
		return 0.0
	return (Time.get_ticks_usec() - chart_start_time) / 1000000.0
