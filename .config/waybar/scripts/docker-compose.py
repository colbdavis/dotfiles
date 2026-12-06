#!/usr/bin/env python3
"""Waybar status and Wofi controls for the coding-agents Compose project."""
import json
from pathlib import Path
import subprocess
import sys

PROJECT = Path.home() / 'Projects/WIP/coding-agents'
COMMAND = ['docker', 'compose', '--project-directory', str(PROJECT)]


def status():
    result = subprocess.run(COMMAND + ['ps', '--all', '--format', 'json'],
                            capture_output=True, text=True, check=True, timeout=3)
    raw = result.stdout.strip()
    containers = (json.loads(raw) if raw.startswith('[') else
                  [json.loads(line) for line in raw.splitlines()])
    active = bool(containers) and all(
        c.get('State') == 'running' and c.get('Health', '') in ('', 'healthy')
        for c in containers)
    detail = ', '.join(f"{c['Service']}: {c['State']}" +
                       (f" ({c['Health']})" if c.get('Health') else '')
                       for c in containers) or 'not started'
    return {'class': 'active' if active else 'inactive',
            'tooltip': 'Docker · coding-agents · ' + detail}


def menu():
    choices = {'Start': ['up', '-d'], 'Stop': ['stop'], 'Restart': ['restart']}
    selection = subprocess.run(
        ['wofi', '--dmenu', '--prompt', 'Docker · coding-agents'],
        input='\n'.join(choices) + '\n', capture_output=True, text=True)
    if selection.returncode == 1:
        return
    selection.check_returncode()
    action = choices.get(selection.stdout.strip())
    if action is None:
        return
    result = subprocess.run(COMMAND + action, capture_output=True, text=True, timeout=600)
    message = ('Completed: ' + selection.stdout.strip() if result.returncode == 0
               else (result.stderr.strip() or result.stdout.strip() or 'Docker command failed'))
    subprocess.run(['notify-send', 'Waybar · Docker', message[-3000:]], check=True, timeout=5)
    result.check_returncode()


if __name__ == '__main__':
    try:
        if sys.argv[1:] == ['menu']:
            menu()
        else:
            print(json.dumps(status()))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        if sys.argv[1:] != ['menu']:
            print(json.dumps({'class': 'inactive', 'tooltip': f'Docker · {error}'}))
        else:
            subprocess.run(['notify-send', 'Waybar · Docker error', str(error)], check=True)
        sys.exit(1)
