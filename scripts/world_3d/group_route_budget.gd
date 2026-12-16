extends RefCounted
## One wall-clock budget for initial player group routes in a rendered frame.
## A route is indivisible. Stop admitting work after it exhausts the budget.
const IMMEDIATE_GROUP_SIZE := 8
const LIMIT_USEC := 7000
var _frame := -1
var _spent_usec := 0

func can_start(frame: int) -> bool:
	if frame != _frame:
		_frame = frame
		_spent_usec = 0
	return _spent_usec < LIMIT_USEC

func record_elapsed(usec: int) -> void:
	_spent_usec += usec
