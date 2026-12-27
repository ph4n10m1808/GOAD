"""The lab has one Sysmon configuration, and it uses only what Sysmon accepts."""
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / 'extensions/sysmon/ansible/roles/sysmon_windows/files/sysmonconfig-export.xml'
# Conditions documented by Sysinternals.
CONDITIONS = {'is', 'is any', 'is not', 'contains', 'contains any', 'contains all', 'excludes', 'excludes any',
              'excludes all', 'begin with', 'not begin with', 'end with', 'not end with', 'less than', 'more than', 'image'}


class SysmonConfigTest(unittest.TestCase):
    def setUp(self):
        self.root = ET.parse(CONFIG).getroot()

    def test_only_one_configuration_file(self):
        self.assertEqual(list(ROOT.glob('**/sysmonconfig*.xml')), [CONFIG])

    def test_conditions_are_supported(self):
        used = {node.get('condition') for node in self.root.iter() if node.get('condition')}
        self.assertLessEqual(used, CONDITIONS)

    def test_soc_events_are_logged(self):
        # Parsed as XML, so a group left inside a comment fails here (events 25 and 26 once did).
        self.assertEqual([g.get('onmatch') for g in self.root.iter('ProcessTampering')], ['exclude'])
        for event in ('NetworkConnect', 'PipeEvent', 'WmiEvent'):
            groups = list(self.root.iter(event))
            self.assertEqual([(g.get('onmatch'), len(g)) for g in groups], [('exclude', 0)], event)
        for event in ('ImageLoad', 'ProcessAccess', 'FileDeleteDetected', 'FileExecutableDetected'):
            groups = list(self.root.iter(event))
            self.assertEqual([g.get('onmatch') for g in groups], ['include'], event)
            self.assertGreater(len(groups[0]), 0, event)

    def image_load_logged(self, **event):
        def match(node):
            value = event.get(node.tag, '').lower()
            words = [word.lower() for word in node.text.split(';')]
            return {'is': value == words[0], 'end with': value.endswith(words[0]),
                    'contains': words[0] in value, 'contains any': any(word in value for word in words),
                    'excludes': words[0] not in value,
                    'excludes any': not any(word in value for word in words)}[node.get('condition')]
        group = next(self.root.iter('ImageLoad'))
        return any(all(map(match, node)) if node.tag == 'Rule' else match(node) for node in group)

    def test_libraries_the_rules_need_are_logged(self):
        system = 'C:\\Windows\\System32\\'
        for image, library, extra in (
                ('C:\\Program Files\\Internet Explorer\\iexplore.exe', 'C:\\Program Files\\Internet Explorer\\iertutil.dll', {}),
                (system + 'fxssvc.exe', system + 'ualapi.dll', {}),
                (system + 'notepad.exe', system + 'TTDRecord.dll', {}),
                (system + 'wbem\\WmiApSrv.exe', 'C:\\Program Files\\VMware\\VMware Tools\\vmStatsProvider\\win32\\vmGuestLib.dll', {}),
                (system + 'svchost.exe', system + 'phoneinfo.dll', {'Signed': 'false'}),
                (system + 'regsvr32.exe', system + 'evil.dll', {'Signed': 'false'}),
                (system + 'dns.exe', system + 'evil.dll', {'Signed': 'false'}),
                (system + 'rundll32.exe', system + 'renamed.dll', {'OriginalFileName': 'COMSVCS.DLL'}),
                (system + 'regsvr32.exe', system + 'scrobj.dll', {}),
                (system + 'svchost.exe', 'C:\\Windows\\Temp\\_MEI1\\python311.dll', {})):
            event = {'Image': image, 'ImageLoaded': library, 'Signed': 'true', **extra}
            self.assertTrue(self.image_load_logged(**event), event)

    def test_ordinary_libraries_are_not_logged(self):
        system = 'C:\\Windows\\System32\\'
        for image, library, signed in (
                (system + 'svchost.exe', system + 'kernel32.dll', 'true'),
                (system + 'svchost.exe', system + 'ualapi.dll', 'true'),
                ('C:\\Program Files\\Internet Explorer\\iexplore.exe', system + 'iertutil.dll', 'true'),
                (system + 'WindowsPowerShell\\v1.0\\powershell.exe', 'C:\\Windows\\assembly\\NativeImages_v4\\System.ni.dll', 'false')):
            self.assertFalse(self.image_load_logged(Image=image, ImageLoaded=library, Signed=signed), library)


    def test_printer_registry_values_are_logged(self):
        # The rule for CVE-2020-1030 needs both values.
        logged = [word for group in self.root.iter('RegistryEvent') if group.get('onmatch') == 'include'
                  for node in group.iter('TargetObject') for word in node.text.split(';')]
        self.assertLessEqual({'\\SpoolDirectory', '\\CopyFiles\\'}, set(logged))


if __name__ == '__main__':
    unittest.main()
