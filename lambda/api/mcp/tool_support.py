'''What the MCP tool modules share: the error a tool raises for the model to
read, and integer argument checking. Standard library only.'''


class ToolError(Exception):
    '''A failure the model should see as a tool result with isError set, as
    opposed to a JSON-RPC protocol error.'''


def int_arg(arguments, name, default, low, high):
    '''An integer argument within bounds, or ToolError. `high` may be None.'''
    value = arguments.get(name, default)
    if isinstance(value, bool) or not isinstance(value, int):
        raise ToolError(f'{name} must be an integer')
    if value < low or (high is not None and value > high):
        bound = f'between {low} and {high}' if high is not None else f'at least {low}'
        raise ToolError(f'{name} must be {bound}')
    return value
