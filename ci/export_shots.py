"""Export named XCTest attachments via xcresulttool into the store pipeline."""
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

LANGUAGES = ("en", "zh-Hans", "zh-Hant", "ja")
SHOT = re.compile(r"store-(?:" + "|".join(LANGUAGES) + r")-\d\d-[a-z0-9-]+(?=[_.\s]|$)")
SCENES = ('01-home', '02-result', '03-preview', '04-batch', '05-rule-card')
EXPECTED = {f"store-{lang}-{scene}" for lang in LANGUAGES for scene in SCENES}
PAID_SHOT = re.compile(r"paid-\d\d-[a-z0-9-]+(?=[_.\s]|$)")
PAID_EXPECTED = {
    "paid-01-quality", "paid-02-quality-result", "paid-03-pdf-link",
    "paid-04-quality-retry", "paid-05-pdf-download",
}


def export_manifest(source: Path, destination: Path, expected=EXPECTED, pattern=SHOT) -> set[str]:
    manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
    files = {}
    for test in manifest:
        for attachment in test.get("attachments", []):
            name = attachment.get("suggestedHumanReadableName", "")
            match = pattern.search(name)
            if not match:
                continue
            shot = match.group()
            if shot not in expected:
                continue
            if shot in files:
                raise ValueError(f"Duplicate XCTest attachment: {shot}")
            file = (source / attachment["exportedFileName"]).resolve()
            if not file.is_relative_to(source.resolve()):
                raise ValueError(f"Invalid attachment path: {shot}")
            with file.open("rb") as stream:
                if stream.read(8) != b"\x89PNG\r\n\x1a\n":
                    raise ValueError(f"Expected PNG in attachment: {shot}")
            files[shot] = file
    if missing := expected - files.keys():
        raise ValueError("Missing XCTest attachments: " + ", ".join(sorted(missing)))
    destination.mkdir(parents=True, exist_ok=True)
    for name, file in files.items():
        shutil.copy2(file, destination / (name + ".png"))
    return set(files)



EFFECT_SAMPLES = (
    'grayscale-scan-noise',
    'small-vector-text',
    'large-photo-page',
    'mixed-text-photo',
    '10-page-document',
    'transparent-art',
)
EFFECT_NAME = re.compile(r'^effect-([a-z0-9-]+)(?=[_.\s]|$)')
EFFECT_OUTPUTS = {f'effect-{sample}.png' for sample in EFFECT_SAMPLES} | {'effect.json'}


def export_effect_manifest(source, destination):
    '''Extract effect evidence independently of the store screenshot bundle.'''
    manifest = json.loads((source / 'manifest.json').read_text(encoding='utf-8'))
    files = {}
    for test in manifest:
        for attachment in test.get('attachments', []):
            match = EFFECT_NAME.match(attachment.get('suggestedHumanReadableName') or '')
            if not match:
                continue
            sample = match[1]
            name = 'effect.json' if sample == 'summary' else f'effect-{sample}.png'
            if name not in EFFECT_OUTPUTS:
                continue
            if name in files:
                raise ValueError(f'Duplicate effect attachment: {name}')
            filename = attachment['exportedFileName']
            file = source / filename
            if (Path(filename).name != filename or '/' in filename or '\\' in filename
                    or not file.resolve().is_relative_to(source.resolve())):
                raise ValueError(f'Invalid effect attachment path: {filename}')
            if name.endswith('.png'):
                with file.open('rb') as stream:
                    header = stream.read(24)
                    complete = False
                    if file.stat().st_size >= 45:
                        stream.seek(-12, 2)
                        complete = stream.read(12) == b'\x00\x00\x00\x00IEND\xaeB\x60\x82'
                if not complete or header[:8] != b'\x89PNG\r\n\x1a\n' or header[12:16] != b'IHDR':
                    raise ValueError(f'Expected effect PNG: {name}')
            files[name] = file
    if missing := EFFECT_OUTPUTS - files.keys():
        raise ValueError('Missing effect attachments: ' + ', '.join(sorted(missing)))

    rows = json.loads(files['effect.json'].read_text(encoding='utf-8'))
    required = {'sample', 'originalBytes', 'outputBytes', 'target', 'passed', 'metric', 'errorValue'}
    if not isinstance(rows, list) or len(rows) != len(EFFECT_SAMPLES):
        raise ValueError('Expected exactly one effect result per sample')
    for row in rows:
        if (not isinstance(row, dict) or not required <= row.keys()
                or not isinstance(row['sample'], str)
                or not isinstance(row['target'], str) or not row['target'].strip()
                or type(row['passed']) is not bool):
            raise ValueError('Invalid effect result')
        for field in ('originalBytes', 'outputBytes'):
            size = row[field]
            if size is None and not row['passed']:
                continue
            if type(size) is not int or size <= 0:
                raise ValueError(f'Invalid size in effect result: {field}')
        value = row['errorValue']
        if value is not None or row['passed']:
            if type(value) not in (int, float) or not math.isfinite(value) or not row['metric']:
                raise ValueError('Invalid effect metric')
    if {row['sample'] for row in rows} != set(EFFECT_SAMPLES):
        raise ValueError('Unexpected or duplicated sample in effect.json')

    folder = destination / 'effect'
    folder.mkdir(parents=True, exist_ok=True)
    for name, file in files.items():
        shutil.copy2(file, folder / name)
    return set(files)


def export_effects(result, destination):
    with tempfile.TemporaryDirectory(prefix='effect-attachments-') as folder:
        raw = Path(folder) / 'attachments'
        subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', str(result),
                        '--output-path', str(raw)], check=True)
        return export_effect_manifest(raw, destination)


if __name__ == '__main__' and '--effects' in sys.argv:
    if len(sys.argv) != 4 or sys.argv[3] != '--effects':
        sys.exit('Usage: export_shots.py <unit.xcresult> <output-directory> --effects')
    print(f'Exported {len(export_effects(Path(sys.argv[1]), Path(sys.argv[2])))} effect attachments')
    sys.exit(0)


if __name__ == "__main__":
    paid = len(sys.argv) == 4 and sys.argv[3] == "--paid"
    if len(sys.argv) != 3 and not paid:
        sys.exit("Usage: export_shots.py <flow.xcresult> <output-directory> [--paid]")
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", sys.argv[1],
                        "--output-path", folder], check=True)
        names = (export_manifest(Path(folder), Path(sys.argv[2]), PAID_EXPECTED, PAID_SHOT) if paid
                 else export_manifest(Path(folder), Path(sys.argv[2])))
        if not paid:
            # 12-03：公共流程只用默认方式调用，又要求通过轮次的 paid-* 截图都导出，否则报「截图导出缺页」；这里顺带导出已有的 paid 截图（不强制齐全）
            manifest = json.loads((Path(folder) / "manifest.json").read_text(encoding="utf-8"))
            for test in manifest:
                for attachment in test.get("attachments", []):
                    match = PAID_SHOT.search(attachment.get("suggestedHumanReadableName", ""))
                    if match and match.group() in PAID_EXPECTED and match.group() not in names:
                        source = Path(folder) / attachment["exportedFileName"]
                        if source.is_file():
                            shutil.copy2(source, Path(sys.argv[2]) / (match.group() + ".png"))
                            names = set(names) | {match.group()}
    print(f"Exported {len(names)} named screenshots")
