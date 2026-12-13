import sys
import yaml

for path in ('.github/workflows/ios.yml', 'ONEECHO/project.yml'):
    try:
        with open(path, encoding='utf-8') as handle:
            data = yaml.safe_load(handle)
    except Exception as error:  # noqa: BLE001
        print('BAD', path, '::', error)
        sys.exit(1)
    print('OK ', path, '::', type(data).__name__)

with open('.github/workflows/ios.yml', encoding='utf-8') as handle:
    workflow = yaml.safe_load(handle)
print('triggers:', sorted(workflow[True].keys()) if True in workflow else sorted(workflow.get('on', {}).keys()))
steps = workflow['jobs']['build']['steps']
print('steps:', [step.get('name') for step in steps])
