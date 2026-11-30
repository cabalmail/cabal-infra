'''An in-memory cabal-agent-access table for the agent access tests
(test_agent_access.py, and the authorizer suites in test_agent_grants.py and
test_agent_oauth.py, which install it so the authorizer's settings read has
somewhere to go).

It understands exactly the request shapes agent_access.py, authorize_agent
and the agent settings endpoints send: a Query on the `user` hash key, a
PutItem optionally conditioned on attribute_not_exists(sk), and an UpdateItem
whose expression is SET / ADD / REMOVE clauses over #name placeholders,
optionally conditioned on attribute_exists(sk).'''
import re


class ConditionalCheckFailed(Exception):
    '''Stand-in for DynamoDB's ConditionalCheckFailedException.'''


class KeyCondition:
    '''What Key(name).eq(value) returns in these tests.'''
    def __init__(self, name, value):
        self.name = name
        self.value = value


class Key:
    '''Stand-in for boto3.dynamodb.conditions.Key.'''
    def __init__(self, name):
        self.name = name

    def eq(self, value):
        '''An equality key condition.'''
        return KeyCondition(self.name, value)


_CLAUSE_RE = re.compile(r'\b(SET|ADD|REMOVE)\b')


class FakeAccessTable:
    '''In-memory cabal-agent-access, keyed (user, sk).'''

    def __init__(self):
        self.rows = {}
        self.queries = []
        self.puts = []
        self.updates = []
        self.fail_reads = False
        self.fail_writes = False

    def query(self, KeyConditionExpression, **_kw):  # pylint: disable=invalid-name
        '''Every row in one user's partition.'''
        self.queries.append(KeyConditionExpression)
        if self.fail_reads:
            raise OSError('dynamodb unavailable')
        assert KeyConditionExpression.name == 'user'
        user = KeyConditionExpression.value
        return {'Items': [_copy(row) for (u, _), row in sorted(self.rows.items())
                          if u == user]}

    def put_item(self, Item, ConditionExpression=None):  # pylint: disable=invalid-name
        '''Stores a row, refusing to overwrite under attribute_not_exists.'''
        self.puts.append(Item)
        if self.fail_writes:
            raise OSError('dynamodb unavailable')
        key = (Item['user'], Item['sk'])
        if ConditionExpression == 'attribute_not_exists(sk)' and key in self.rows:
            raise ConditionalCheckFailed()
        self.rows[key] = _copy(Item)

    def update_item(self, Key, UpdateExpression, ExpressionAttributeNames=None,  # pylint: disable=invalid-name,redefined-outer-name
                    ExpressionAttributeValues=None, ConditionExpression=None):
        '''Applies SET / ADD / REMOVE clauses to a row.'''
        self.updates.append({'Key': Key, 'UpdateExpression': UpdateExpression,
                             'ExpressionAttributeNames': ExpressionAttributeNames,
                             'ExpressionAttributeValues': ExpressionAttributeValues,
                             'ConditionExpression': ConditionExpression})
        if self.fail_writes:
            raise OSError('dynamodb unavailable')
        key = (Key['user'], Key['sk'])
        if ConditionExpression == 'attribute_exists(sk)' and key not in self.rows:
            raise ConditionalCheckFailed()
        row = self.rows.setdefault(key, dict(Key))
        names = ExpressionAttributeNames or {}
        values = ExpressionAttributeValues or {}
        parts = _CLAUSE_RE.split(UpdateExpression)
        for verb, body in zip(parts[1::2], parts[2::2]):
            for clause in (c.strip() for c in body.split(',') if c.strip()):
                if verb == 'SET':
                    name, value = (side.strip() for side in clause.split('='))
                    row[names.get(name, name)] = _copy(values[value])
                elif verb == 'ADD':
                    name, value = clause.split()
                    attr = names.get(name, name)
                    row[attr] = set(row.get(attr) or set()) | set(values[value])
                else:
                    row.pop(names.get(clause, clause), None)

    def row(self, user, sk):
        '''The stored row, or None.'''
        return self.rows.get((user, sk))


def _copy(value):
    if isinstance(value, dict):
        return {k: _copy(v) for k, v in value.items()}
    if isinstance(value, set):
        return set(value)
    return value
