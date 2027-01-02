from pathlib import Path
import subprocess,sys,json
root=Path.home()/'.codex/skills'
plan=json.loads(Path('assets/village.json').read_text())
subprocess.run([sys.executable, root/"flutter-sprite-stack-gpu-sprites/scripts/validate_stack.py", "assets/nina.png", "--slices", "36", "--frames", "9", "--strict"], check=True)
for name,info in plan['stacks'].items():
    subprocess.run([sys.executable,root/'flutter-sprite-stack-gpu-sprites/scripts/validate_stack.py','assets/'+name+'.png','--slices',str(info['slices']),'--strict'],check=True)
subprocess.run([sys.executable,root/'flutter-sprite-stack-gpu-world/scripts/scene_budget.py','assets/village.json'],check=True)
