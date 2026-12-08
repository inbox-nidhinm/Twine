#!/bin/zsh
# Puts the test driver into the app: copies SelfTest.swift in and adds the one
# line that starts it when a project's tab first shows. Undo with
# remove-hook.sh before committing.
cd "$(dirname "$0")/../.."
cp Tools/SelfTest/SelfTest.swift Twine/App/SelfTest.swift
grep -q "SelfTest.run" Twine/Document/EditorWindowController.swift || python3 - <<'PY'
p='Twine/Document/EditorWindowController.swift'
s=open(p).read()
s=s.replace("        OpenProjects.shared.show(document)\n    }\n",
            "        OpenProjects.shared.show(document)\n        SelfTest.run(window: MainWindow.window, controller: controller, menus: menus)\n    }\n",1)
open(p,'w').write(s)
PY
grep -c "SelfTest.run" Twine/Document/EditorWindowController.swift
