#!/usr/bin/env python3
"""Generate .frag assets and binding metadata for all single-pass scenes.

Use --output-dir examples/flutter_shader_gallery/shaders from the repository.
The installed skill can generate into any Flutter project's shaders/ folder.
This generates source, without running Flutter, rendering images or tests.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

import flutter_tools as ft
import glsl_tools as gt


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', type=Path, default=Path('shaders'))
    parser.add_argument('--check', action='store_true', help='inspect source drift without writing')
    args = parser.parse_args()
    library = gt.Library(target='flutter')
    assets: dict[str, str] = {}
    entries = []
    for template in sorted(gt.TEMPLATE_DIR.glob('*.glsl')):
        source = template.read_text(encoding='utf-8')
        try:
            fragment = ft.bundle(library, source, gt.bundle_source)
        except ft.FlutterPortError as exc:
            parser.exit(1, f'{template.name}: {exc}\n')
        name = template.with_suffix('.frag').name
        assets[name] = fragment
        entries.append({'id': template.stem, 'asset': name, 'source': f'templates/{template.name}',
                        'sha256': hashlib.sha256(fragment.encode('utf-8')).hexdigest(),
                        **ft.uniform_manifest(fragment)})
    assets['manifest.json'] = json.dumps({
        'schema_version': 1,
        'coordinates': 'Flutter local logical size; bottom-left scene coordinates and mouse',
        'output': 'premultiplied RGBA; scene mainImage returns straight display RGB',
        'validation': 'generated source only; Flutter compilation and backend rendering remain necessary',
        'shaders': entries,
    }, indent=2) + '\n'
    stale = []
    for name, content in assets.items():
        target = args.output_dir / name
        if args.check:
            if not target.is_file() or target.read_text(encoding='utf-8') != content:
                stale.append(name)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(content, encoding='utf-8')
    if stale:
        print('Stale Flutter assets: ' + ', '.join(stale))
        return 1
    verb = 'Inspected' if args.check else 'Generated'
    print(f'{verb} {len(entries)} Flutter shader assets and manifest at {args.output_dir}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
