"""Builds a single self-contained demo file of the team portal.

Usage: python3 team/tests/build_demo_file.py OUTPUT.html

Inlines the stylesheet, the bundled libraries, config.js and demo.js so the
page opens from disk with a double-click. Demo mode only: the Supabase
library is left out, so it cannot reach the real backend.
"""
import os
import re
import sys

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(here)
read = lambda p: open(os.path.join(root, p), encoding='utf-8').read()

def inline_js(code):
    return '<script>\n' + code.replace('</script', '<\\/script') + '\n</script>'

html = read('index.html')
html = html.replace('<link rel="stylesheet" href="tailwind.css" />', '<style>\n' + read('tailwind.css') + '\n</style>')

def vendor(m):
    return inline_js(read(m.group(1)))
html = re.sub(r'<script defer src="(vendor/[^"]+)"></script>', vendor, html)

start = html.index('<script src="config.js"></script>')
loader = html.index("if (new URLSearchParams(location.search).has('demo'))")
end = html.index('</script>', loader) + len('</script>')
html = html[:start] + inline_js(read('config.js')) + '\n' + inline_js(read('demo.js')) + html[end:]
html = html.replace('<title>Team Portal · LevinKong</title>', '<title>Team Portal (Demo) · LevinKong</title>')
assert 'src="vendor/' not in html and 'href="tailwind.css"' not in html and 'supabase-js' not in html

out = sys.argv[1]
open(out, 'w', encoding='utf-8').write(html)
print(f'wrote {out} ({len(html) // 1024} KB)')
