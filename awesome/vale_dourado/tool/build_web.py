"""Build a portable web ZIP and verify the WebGL shader assets."""
import json
from pathlib import Path
import subprocess
from zipfile import ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
WEB = ROOT / 'build/web'
OUTPUT = ROOT / 'build/vale-dourado-web.zip'


def verify(archive):
    if archive.testzip() or any(Path(name).name == '.gitignore' for name in archive.namelist()):
        raise ValueError('Invalid web archive or embedded Git exclusions')
    for package in ('flutter_scene', 'flutter_sprite_stack_gpu'):
        prefix = f'assets/packages/{package}/flutter_scene_generated/'
        manifest = json.loads(archive.read(prefix + 'manifest.json'))
        entries = [entry for entry in manifest['entries'] if entry.get('target') == 'openglEs']
        if not entries:
            raise ValueError(f'Missing WebGL assets for {package}')
        if package == 'flutter_sprite_stack_gpu' and not any(
            e['id'] == 'sprite_stack' and e['family'] == 'shaderBundle' for e in entries
        ):
            raise ValueError('Missing sprite_stack shader')
        for entry in entries:
            if not archive.getinfo(prefix + entry['file']).file_size:
                raise ValueError(f'Empty generated asset: {entry["file"]}')


def package_web():
    with ZipFile(OUTPUT, 'w', ZIP_DEFLATED) as archive:
        for path in sorted(WEB.rglob('*')):
            # Scene's generated source-only Git exclusions would hide the
            # actual shader files when committing the extracted site.
            if not path.is_file() or path.name in {'.gitignore', '.last_build_id'}:
                continue
            name = path.relative_to(WEB).as_posix()
            if name == 'index.html':
                html = path.read_text(encoding='utf-8')
                archive.writestr(name, html.replace('<base href="/">', '<base href="./">'))
            else:
                archive.write(path, name)
    with ZipFile(OUTPUT) as archive:
        verify(archive)
    print(OUTPUT)


if __name__ == '__main__':
    subprocess.run(['flutter', 'build', 'web', '--release', '--no-web-resources-cdn'],
                   cwd=ROOT, check=True)
    package_web()
