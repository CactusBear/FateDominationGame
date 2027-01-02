"""Stamp the build date in an export copy of project.godot."""

import argparse
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
import re


def current_build_date() -> str:
    return datetime.now(timezone(timedelta(hours=8))).date().isoformat()


def stamp_project(text: str, build_date: str) -> str:
    if date.fromisoformat(build_date).isoformat() != build_date:
        raise ValueError('构建日期格式必须是 YYYY-MM-DD')
    section = re.search(r'(?ms)^\[application\]\n.*?(?=^\[|\Z)', text)
    if section is None:
        raise ValueError('project.godot 缺少 [application] 配置段')
    header, body = section.group().split('\n', 1)
    body = re.sub(r'(?m)^config/build_date[^\S\n]*=.*\n?', '', body)
    return text[:section.start()] + f'{header}\nconfig/build_date="{build_date}"\n{body}' + text[section.end():]


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project_file', type=Path)
    args = parser.parse_args()
    build_date = current_build_date()
    text = args.project_file.read_text(encoding='utf-8-sig')
    args.project_file.write_text(stamp_project(text, build_date), encoding='utf-8', newline='\n')
    print(f'BUILD_DATE={build_date}')
