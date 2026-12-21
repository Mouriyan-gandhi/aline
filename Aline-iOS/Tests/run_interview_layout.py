"""Render and measure the actual shared question card using native SwiftUI on macOS."""
import os
from pathlib import Path
import subprocess
import tempfile

frontend=Path(__file__).resolve().parents[1]
app=frontend/'Aline'
backend=frontend.parent/'Aline-Backend'
if not backend.exists(): backend=frontend.parent
source=(app/'Views/Community/CommunityView.swift').read_text()
start=source.index('public struct InterviewQuestionItemCard: View')
end=source.index('// MARK: - Interview Question Detail View',start)
env=dict(os.environ,DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
with tempfile.TemporaryDirectory(prefix='aline-card-layout-') as tmp:
    folder=Path(tmp)
    card=folder/'ActualInterviewQuestionItemCard.swift'
    card.write_text('import SwiftUI\n'+source[start:end])
    binary=folder/'layout-smoke'
    subprocess.run(['xcrun','swiftc','-parse-as-library','-module-cache-path',str(folder/'modules'),
                    str(app/'Theme/AlineTheme.swift'),str(app/'Models/InterviewQuestion.swift'),
                    str(card),str(frontend/'Tests/InterviewCardLayoutSmoke.swift'),'-o',str(binary)],env=env,check=True)
    subprocess.run([str(binary),str(backend/'backend/catalog/interviews.json')],env=env,check=True)
