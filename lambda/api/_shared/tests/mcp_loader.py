'''Loads the /mcp handler for its two test suites. Not a test module itself
(no test_ prefix).

The handler imports feed_tools, which binds the RSS tables through rss_api at
import, so it is loaded under the RSS suites' in-memory fakes. unittest
discover imports every suite into one process, and the suites after these
install fakes of their own, so everything this load put in sys.modules on the
RSS side is taken out again; the callers keep the references they need.'''
import importlib
import os
import sys

_MCP_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.abspath(__file__)))), 'mcp')
_BOTO = ('boto3', 'boto3.dynamodb', 'boto3.dynamodb.conditions', 'botocore',
         'botocore.exceptions')
_LOADED = ('rss_api_fakes', 'rss_api', 'feed_tools')


def load_mcp():
    '''(handler module, rss_api_fakes, rss_api), fresh and bound together.'''
    if _MCP_DIR not in sys.path:
        sys.path.insert(0, _MCP_DIR)
    saved = {name: sys.modules.get(name) for name in _BOTO + _LOADED}
    for name in _LOADED:
        sys.modules.pop(name, None)
    try:
        fakes = importlib.import_module('rss_api_fakes')
        return fakes.load_handler('mcp'), fakes, sys.modules['rss_api']
    finally:
        for name, module in saved.items():
            if module is None:
                sys.modules.pop(name, None)
            else:
                sys.modules[name] = module
