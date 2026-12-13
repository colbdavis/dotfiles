"""Docker dock status and menu regression tests without changing containers."""
import importlib.util
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    'dock_docker', Path(__file__).resolve().parents[1] / 'scripts/docker-compose.py')
docker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(docker)


class DockerTests(unittest.TestCase):
    def test_status_states(self):
        for payload, expected in [('', 'inactive'),
                ('{"Service":"agents","State":"running","Health":""}', 'active'),
                ('[{"Service":"agents","State":"exited"}]', 'inactive'),
                ('[{"Service":"agents","State":"running","Health":"unhealthy"}]', 'inactive')]:
            with self.subTest(payload=payload), patch.object(docker.subprocess, 'run',
                    return_value=subprocess.CompletedProcess([], 0, payload, '')):
                self.assertEqual(docker.status()['class'], expected)

    def test_start(self):
        with patch.object(docker.subprocess, 'run', side_effect=[
                subprocess.CompletedProcess([], 0, 'Start\n', ''),
                subprocess.CompletedProcess([], 0, '', ''),
                subprocess.CompletedProcess([], 0)]) as run:
            docker.menu()
            self.assertEqual(run.call_args_list[1].args[0], docker.COMMAND + ['up', '-d'])

    def test_cancel(self):
        with patch.object(docker.subprocess, 'run', return_value=
                subprocess.CompletedProcess([], 1, '', '')) as run:
            docker.menu()
            self.assertEqual(run.call_count, 1)

    def test_daemon_error(self):
        with patch.object(docker.subprocess, 'run', side_effect=
                subprocess.CalledProcessError(1, ['docker'])):
            with self.assertRaises(subprocess.CalledProcessError):
                docker.status()
