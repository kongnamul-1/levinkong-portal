"""Builds a single self-contained demo file of the client page.

Usage: python3 clients/tests/build_demo_file.py OUTPUT.html

Inlines config.js, pdf-lib, pdf-fill.js and demo.js so the page opens from
disk with a double-click. Demo mode only: no Supabase library is included,
so it cannot talk to the real backend.
"""
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(here)
read = lambda p: open(os.path.join(root, p), encoding='utf-8').read()

html = read('index.html')
start = html.index('<script src="config.js"></script>')
loader = html.index("if (new URLSearchParams")
end = html.index('</script>', loader) + len('</script>')

def inline(code):
    return '<script>\n' + code.replace('</script', '<\\/script') + '\n</script>'

scripts = [read('config.js'), read('vendor/pdf-lib-1.17.1.min.js'), read('pdf-fill.js'), read('demo.js')]
html = html[:start] + '\n'.join(inline(c) for c in scripts) + html[end:]
html = html.replace('<title>Client Portal · LevinKong</title>', '<title>Client Portal (Demo) · LevinKong</title>')
assert 'vendor/supabase' not in html

out = sys.argv[1]
open(out, 'w', encoding='utf-8').write(html)
print(f'wrote {out} ({len(html) // 1024} KB)')
