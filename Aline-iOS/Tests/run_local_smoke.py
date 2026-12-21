"""Run the Swift HTTP and real view-model smoke tests against a disposable fixture backend.
Invoke with the Python interpreter containing backend/requirements.txt dependencies.
Requires Xcode 27 and a Mac that can run its SwiftUI frameworks.
"""
import os
import html
import zipfile
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

frontend = Path(__file__).resolve().parents[1]
backend = frontend.parent / 'Aline-Backend'
if not backend.exists():
    backend = frontend.parent  # combined GitHub repository layout
app = frontend / 'Aline'
env = dict(os.environ)
only = env.get('ALINE_SMOKE_ONLY')
env['SEED_INTERVIEW_CATALOG'] = '1' if only in {'interview-catalog', 'interview-actions', 'community-actions'} else '0'
env['ALINE_TESTING_INSECURE_BACKEND'] = '1'
xcode = Path('/Applications/Xcode.app/Contents/Developer')
if xcode.exists():
    env.setdefault('DEVELOPER_DIR', str(xcode))
with tempfile.TemporaryDirectory(prefix='aline-contract-') as tmp:
    scratch = Path(tmp)
    env['ALINE_DATA_DIR'] = str(scratch / 'data')
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    env['ALINE_API_BASE_URL'] = 'http://127.0.0.1:' + str(port)
    env['ALINE_TEST_AUTH_URL'] = env['ALINE_API_BASE_URL'] + '/__test_auth'
    if not env.get('ALINE_TEST_RESUME'):
        # Minimal valid text PDF, built locally so tests do not need personal files.
        stream = b'BT /F1 12 Tf 20 60 Td (Resume upload fixture) Tj ET'
        objects = [b'<< /Type /Catalog /Pages 2 0 R >>',
                   b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
                   b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 100] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
                   b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
                   b'<< /Length ' + str(len(stream)).encode() + b' >>\nstream\n' + stream + b'\nendstream']
        pdf = b'%PDF-1.4\n'
        offsets = [0]
        for index, obj in enumerate(objects, 1):
            offsets.append(len(pdf))
            pdf += str(index).encode() + b' 0 obj\n' + obj + b'\nendobj\n'
        xref = len(pdf)
        pdf += b'xref\n0 6\n0000000000 65535 f \n'
        pdf += b''.join(('%010d 00000 n \n' % offset).encode() for offset in offsets[1:])
        pdf += b'trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n' + str(xref).encode() + b'\n%%EOF'
        fixture = scratch / 'ResumeFixture.pdf'
        fixture.write_bytes(pdf)
        env['ALINE_TEST_RESUME'] = str(fixture)
    if not env.get('ALINE_DOCX_TEST'):
        docx = scratch / 'ResumeFixture.docx'
        paragraphs = ['Jane Example', 'jane@example.test', 'Technical Skills', 'Languages: Python, Swift']
        xml = '<?xml version="1.0"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>' + ''.join('<w:p><w:r><w:t>' + html.escape(p) + '</w:t></w:r></w:p>' for p in paragraphs) + '</w:body></w:document>'
        with zipfile.ZipFile(docx,'w',zipfile.ZIP_DEFLATED) as archive:
            archive.writestr('[Content_Types].xml','<Types/>')
            archive.writestr('word/document.xml',xml)
        env['ALINE_DOCX_TEST'] = str(docx)
    with (scratch / 'server.log').open('w') as serverlog:
        server = subprocess.Popen([sys.executable, str(backend / 'tests/local_server.py'), str(port)], env=env, stdout=serverlog, stderr=serverlog)
        try:
            for _ in range(100):
                if server.poll() is not None:
                    raise RuntimeError((scratch / 'server.log').read_text())
                try:
                    urllib.request.urlopen(env['ALINE_API_BASE_URL'] + '/health', timeout=0.2).close()
                    break
                except OSError:
                    time.sleep(0.1)
            else:
                raise RuntimeError('Local fixture server did not become ready')
            record = (app / 'Services/ResumeRecord.swift').read_text()
            # Exact Codable storage fields, excluding UI-dependent conversion methods.
            record = record[:record.index('    static let cardPalette:')] + '}\n'
            mirror = scratch / 'ContractResumeRecord.swift'
            mirror.write_text(record.replace('import SwiftUI', 'import Foundation'))
            views = (app / 'Views/MainAppView.swift').read_text()
            start = views.index('struct CommunityNotificationItem:')
            end = views.index('    static let samples:', start)
            filters = views.index('enum CommunityNotificationFilter:')
            notification = scratch / 'NotificationTypes.swift'
            notification.write_text('import SwiftUI\n' + views[start:end] + '}\n' + views[filters:])
            common = ['xcrun', 'swiftc', '-D', 'ALINE_TESTING', '-parse-as-library', '-module-cache-path', str(scratch / 'modules')]
            contract_sources = [app / 'Services/APIClient.swift', app / 'Services/SupabaseAuth.swift', app / 'Services/APIModels.swift', mirror, frontend / 'Tests/ContractSmoke.swift']
            vm_sources = [p for folder in ['Models', 'Theme', 'ViewModels', 'Services'] for p in sorted((app / folder).glob('*.swift'))] + [notification, frontend / 'Tests/ViewModelSmoke.swift']
            state_sources = vm_sources[:-1] + [frontend / 'Tests/RequestStateSmoke.swift']
            upload_sources = vm_sources[:-1] + [frontend / 'Tests/ResumeUploadSmoke.swift']
            export_sources = vm_sources[:-1] + [frontend / 'Tests/ResumePDFExportSmoke.swift']
            auth_sources = vm_sources[:-1] + [frontend / 'Tests/AuthSmoke.swift']
            ai_sources = vm_sources[:-1] + [frontend / 'Tests/OnDeviceAISmoke.swift']
            for name, sources in [('contracts', contract_sources), ('viewmodels', vm_sources), ('request-state', state_sources), ('opportunity-preparation', vm_sources[:-1] + [frontend / 'Tests/OpportunityPreparationSmoke.swift']), ('resume-upload', upload_sources), ('pdf-export', export_sources), ('auth', auth_sources), ('on-device-ai', ai_sources), ('resume-analysis', vm_sources[:-1] + [frontend / 'Tests/ResumeAnalysisSmoke.swift']), ('certificate-analysis', [app / 'Services/CertificateAnalysis.swift', frontend / 'Tests/CertificateAnalysisSmoke.swift']), ('company-identity', [app / 'Services/CompanyIdentity.swift', frontend / 'Tests/CompanyIdentitySmoke.swift']), ('interview-catalog', vm_sources[:-1] + [frontend / 'Tests/InterviewCatalogSmoke.swift']), ('interview-actions', vm_sources[:-1] + [frontend / 'Tests/InterviewActionsSmoke.swift']), ('community-actions', vm_sources[:-1] + [frontend / 'Tests/CommunityActionsSmoke.swift'])]:
                if only and name != only: continue
                if name in {'interview-catalog', 'interview-actions', 'community-actions'} and only != name: continue
                executable = scratch / name
                subprocess.run(common + [str(p) for p in sources] + ['-o', str(executable)], env=env, check=True)
                run_env = dict(env)
                if name == 'auth': run_env['ALINE_TESTING_INSECURE_BACKEND'] = '0'
                subprocess.run([str(executable)], env=run_env, check=True)
        finally:
            server.terminate()
            try:
                server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait()
