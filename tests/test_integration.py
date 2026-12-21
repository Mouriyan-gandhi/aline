"""Local HTTP contract checks; uses disposable SQLite and deterministic jobs, no live scraping.
Run from backend's parent: PYTHONPATH=backend python -m unittest discover -s tests -v
"""
import base64
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from fastapi.testclient import TestClient
from app import community_db as db, main
from app.schemas import Job


class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dbpatch = patch.object(db, 'DB_PATH', Path(self.tmp.name) / 'test.db')
        self.dbpatch.start()
        self.envpatch = patch.dict(os.environ, {'SEED_DEMO_QUESTIONS': '0', 'SEED_INTERVIEW_CATALOG': '0', 'ALINE_AUTH_MODE': 'development'})
        self.envpatch.start()
        main.cache = main.JobsCache()
        job = Job(id='test-job', company='Test Company', platform='test', title='Software Engineer Intern', location='Bengaluru, India', apply_url='https://example.com/apply/test-job', extracted_skills=['Python'], description='Internship for a Python engineer', salary='INR 30,000/month')
        async def scrape():
            return {main._company_key(main.COMPANIES[0]): ([job], True)}
        self.scrapepatch = patch.object(main, 'scrape_all', scrape)
        self.scrapepatch.start()
        self.client = TestClient(main.app)
        self.client.__enter__()

    def tearDown(self):
        self.client.__exit__(None, None, None)
        self.scrapepatch.stop()
        self.envpatch.stop()
        self.dbpatch.stop()
        self.tmp.cleanup()

    def request(self, method, path, **kwargs):
        response = self.client.request(method, path, **kwargs)
        self.assertTrue(response.is_success, response.text)
        return response.json()

    def test_onboarding_profile_jobs_recommendations_and_marks(self):
        profile = self.request('GET', '/profile', params={'device_id': 'alice'})
        self.assertIsNone(profile['name'])
        data = dict(device_id='alice', name='Alice', graduation_year=2028, career_stage='Student', skills=['Python'], preferences={'preferred_roles': ['Software Engineering'], 'preferred_locations': ['Bengaluru'], 'experience_level': 'Student'})
        saved = self.request('PUT', '/profile', json=data)
        self.assertEqual(saved['preferences']['preferred_roles'], ['Software Engineering'])
        jobs = self.request('GET', '/jobs')
        self.assertEqual(len(jobs), 1)
        self.assertEqual(jobs[0]['salary'], 'INR 30,000/month')
        first = self.client.get('/jobs')
        self.assertEqual(self.client.get('/jobs', headers={'If-None-Match': first.headers['etag']}).status_code, 304)
        recommendations = self.request('GET', '/recommendations', params={'device_id': 'alice'})
        self.assertEqual(recommendations['results'][0]['job_id'], 'test-job')
        self.request('PUT', '/jobs/test-job/mark', json={'device_id': 'alice', 'liked': True})
        self.request('PUT', '/jobs/test-job/mark', json={'device_id': 'alice', 'applied': True})
        marks = self.request('GET', '/jobs/marks', params={'device_id': 'alice'})
        self.assertTrue(marks[0]['liked'] and marks[0]['applied'])
        self.assertIsNotNone(marks[0]['applied_at'])
        self.assertEqual(self.request('GET', '/jobs/marks', params={'device_id': 'bob'}), [])
        self.request('PUT', '/jobs/test-job/dismiss', json={'device_id': 'alice', 'dismissed': True})
        self.assertIn('test-job', self.request('GET', '/recommendations', params={'device_id': 'alice'})['dismissed_job_ids'])

    def test_job_feed_compression_streaming_and_etag_cache(self):
        import asyncio
        import httpx
        import threading
        self.request('GET', '/jobs')
        original = main._compress_jobs
        started, release = threading.Event(), threading.Event()
        def slow_compress(jobs):
            started.set()
            release.wait(5)
            return original(jobs)
        async def exercise():
            # Separate ASGI requests share an event loop: health must finish while
            # serialization/compression is still blocked in the worker thread.
            async with httpx.AsyncClient(transport=httpx.ASGITransport(app=main.app), base_url='http://testserver') as client:
                feed = asyncio.create_task(client.get('/jobs', headers={'Accept-Encoding': 'gzip'}))
                try:
                    while not started.is_set(): await asyncio.sleep(0.01)
                    health = await asyncio.wait_for(client.get('/health'), timeout=1)
                    self.assertEqual(health.status_code, 200)
                finally:
                    release.set()
                return await feed
        main.cache.feed_version = None
        previous_loop = asyncio.get_event_loop()
        try:
            with patch.object(main, '_compress_jobs', slow_compress): compressed = asyncio.run(exercise())
        finally:
            asyncio.set_event_loop(previous_loop)
        self.assertEqual(compressed.json()[0]['id'], 'test-job')
        self.assertEqual(compressed.headers['content-encoding'], 'gzip')
        with patch.object(main, '_compress_jobs', side_effect=AssertionError('unchanged feed was recompressed')):
            self.assertEqual(self.client.get('/jobs', headers={'Accept-Encoding':'gzip'}).json(), compressed.json())
        self.assertEqual(self.client.get('/jobs', headers={'Accept-Encoding':'identity'}).json(), compressed.json())
        self.assertEqual(self.client.get('/jobs', headers={'If-None-Match':compressed.headers['etag']}).status_code,304)

    def test_community_nested_comments_notifications_and_permissions(self):
        post = self.request('POST', '/community/discussions', json={'device_id': 'alice', 'category': 'General Discussion', 'company': 'Test Company', 'title': 'Preparation', 'body': 'A question about careers', 'topics': ['Career advice']})
        path = '/community/discussions/' + post['id']
        comment = self.request('POST', path + '/comments', json={'device_id': 'bob', 'body': 'A reply'})
        self.request('POST', path + '/comments', json={'device_id': 'alice', 'body': 'Thanks', 'parent_id': comment['id']})
        self.assertEqual(len(self.request('GET', path, params={'device_id': 'alice'})['comments']), 2)
        self.assertTrue(self.request('POST', path + '/like', params={'device_id': 'bob'})['liked'])
        self.assertTrue(self.request('POST', path + '/save', params={'device_id': 'alice'})['saved'])
        self.assertTrue(self.request('POST', '/community/following/Test%20Company', params={'device_id': 'alice'})['following'])
        self.assertEqual(self.request('POST', path + '/share')['shares_count'], 1)
        notifications = self.request('GET', '/community/notifications', params={'device_id': 'alice'})
        self.assertTrue(any(x['kind'] == 'commented_on_post' for x in notifications))
        self.assertEqual(self.client.delete('/community/comments/' + comment['id'], params={'device_id': 'alice'}).status_code, 403)
        self.request('DELETE', '/community/comments/' + comment['id'], params={'device_id': 'bob'})
        self.assertEqual(self.request('GET', path, params={'device_id': 'alice'})['comments'], [])

    def test_resume_files_feedback_deletion_and_identity_isolation(self):
        document = {'schema_version': 1, 'id': 'resume-1', 'title': 'Alice resume', 'summary': 'Python engineer'}
        for device in ['alice', 'bob']:
            self.request('PUT', '/resumes/resume-1', json={'device_id': device, 'data': document})
        self.assertEqual(self.request('GET', '/resumes', params={'device_id': 'alice'})[0]['data'], document)
        payload = b'%PDF-1.4\nlocal fixture'
        self.request('PUT', '/files/achievement-1', json={'device_id': 'alice', 'filename': 'certificate.pdf', 'content_type': 'application/pdf', 'data_base64': base64.b64encode(payload).decode()})
        self.assertEqual(self.client.get('/files/achievement-1', params={'device_id': 'alice'}).content, payload)
        self.assertEqual(self.client.get('/files/achievement-1', params={'device_id': 'bob'}).status_code, 404)
        self.assertEqual(self.client.put('/files/bad', json={'device_id': 'alice', 'filename': 'file.docx', 'content_type': 'application/octet-stream', 'data_base64': 'eA=='}).status_code, 415)
        self.request('POST', '/feedback', json={'device_id': 'alice', 'category': 'General', 'message': 'Local test'})
        self.request('DELETE', '/profile', params={'device_id': 'alice'})
        self.assertEqual(self.request('GET', '/resumes', params={'device_id': 'alice'}), [])
        self.assertEqual(len(self.request('GET', '/resumes', params={'device_id': 'bob'})), 1)
        self.assertEqual(self.client.get('/files/achievement-1', params={'device_id': 'alice'}).status_code, 404)

    def test_discussion_experience_metadata_roundtrip_and_migration(self):
        metadata = dict(interview_stage='Technical', application_route='Referral', current_status='Offer',
                        time_at_company='Summer', experience_role='Software Engineer')
        payload = dict(device_id='alice', category='Interview Experience', company='Test Company',
                       title='Interview details', body='My actual experience', **metadata)
        post = self.request('POST', '/community/discussions', json=payload)
        for key, value in metadata.items():
            self.assertEqual(post[key], value)
        detail = self.request('GET', '/community/discussions/' + post['id'], params={'device_id': 'bob'})
        for key, value in metadata.items():
            self.assertEqual(detail[key], value)
        self.assertEqual(self.client.post('/community/discussions', json=dict(payload, interview_stage='x' * 201)).status_code, 422)
        # A database created before these optional fields must keep its posts through migration.
        import sqlite3
        with db._connection() as connection:
            for column in metadata:
                connection.execute('ALTER TABLE discussions DROP COLUMN ' + column)
        db.init_db()
        restored = self.request('GET', '/community/discussions/' + post['id'])
        self.assertEqual(restored['body'], payload['body'])
        self.assertIsNone(restored['interview_stage'])

    def test_verified_auth_ignores_spoofed_device_id_and_isolates_accounts(self):
        from app import auth
        alice = '11111111-1111-4111-8111-111111111111'
        bob = '22222222-2222-4222-8222-222222222222'
        async def verify(token):
            if token == 'token-alice': return alice
            if token == 'token-bob': return bob
            raise auth.InvalidSession()
        with patch.dict(os.environ, {'ALINE_AUTH_MODE': 'supabase'}), patch.object(auth, 'fetch_user', verify):
            self.assertEqual(self.client.get('/profile', params={'device_id': 'alice'}).status_code, 401)
            self.assertEqual(self.client.get('/health').status_code, 200)
            a = {'Authorization': 'Bearer token-alice'}
            b = {'Authorization': 'Bearer token-bob'}
            self.request('PUT', '/profile', headers=a, json={'device_id': bob, 'name': 'Alice private name', 'onboarding_completed': True})
            self.request('PUT', '/profile', headers=b, json={'device_id': alice, 'name': 'Bob private name'})
            profile = self.client.get('/profile', headers=a, params={'device_id': bob})
            self.assertEqual(profile.headers['cache-control'], 'no-store')
            self.assertEqual(profile.json()['name'], 'Alice private name')
            self.assertTrue(profile.json()['onboarding_completed'])
            self.assertEqual(self.request('GET', '/profile', headers=b, params={'device_id': alice})['name'], 'Bob private name')
            self.request('PUT', '/resumes/same-id', headers=a, json={'device_id': bob, 'data': {'title': 'Alice resume'}})
            self.assertEqual(self.request('GET', '/resumes', headers=b, params={'device_id': alice}), [])
            self.assertEqual(self.client.get('/profile', headers={'Authorization': 'Bearer invalid'}, params={'device_id': alice}).status_code, 401)
            # No partial fake account deletion while backend admin configuration is missing.
            self.assertEqual(self.client.delete('/profile', headers=a, params={'device_id': bob}).status_code, 503)
            self.assertEqual(self.request('GET', '/profile', headers=a, params={'device_id': bob})['name'], 'Alice private name')
        self.assertIsNone(auth.account_subject.get())

    def test_auth_verifier_uses_supabase_and_rejects_invalid_upstream_responses(self):
        import asyncio
        import httpx
        from app import auth
        real_client = httpx.AsyncClient
        account = '11111111-1111-4111-8111-111111111111'
        def run(status, body):
            def handler(request):
                self.assertEqual(str(request.url), auth.SUPABASE_URL + '/auth/v1/user')
                self.assertEqual(request.headers['authorization'], 'Bearer fixture-access')
                self.assertEqual(request.headers['apikey'], auth.SUPABASE_PUBLISHABLE_KEY)
                return httpx.Response(status, json=body)
            transport = httpx.MockTransport(handler)
            def factory(**kwargs): return real_client(transport=transport, **kwargs)
            previous_loop = asyncio.get_event_loop()
            with patch.object(auth.httpx, 'AsyncClient', factory):
                try: return asyncio.run(auth.fetch_user('fixture-access'))
                finally: asyncio.set_event_loop(previous_loop)
        self.assertEqual(run(200, {'id': account}), account)
        for status, body in [(401, {}), (200, {'id': 'not-an-account'}), (200, {'id': account, 'is_anonymous': True})]:
            with self.assertRaises(auth.InvalidSession): run(status, body)
        with self.assertRaises(auth.AuthUnavailable): run(503, {})

    def test_auth_outage_fails_closed_and_dev_mode_is_refused_on_render(self):
        from app import auth
        async def unavailable(token): raise auth.AuthUnavailable()
        with patch.dict(os.environ, {'ALINE_AUTH_MODE': 'supabase'}), patch.object(auth, 'fetch_user', unavailable):
            self.assertEqual(self.client.get('/profile', headers={'Authorization': 'Bearer token'}, params={'device_id': 'alice'}).status_code, 503)
        with patch.dict(os.environ, {'ALINE_AUTH_MODE': 'development', 'RENDER': 'true'}):
            self.assertEqual(self.client.get('/profile', params={'device_id': 'alice'}).status_code, 503)

    def test_removing_achievement_attachment_removes_bytes_transactionally(self):
        entry = {'id': 'credential-file', 'title': 'Credential', 'attachment_name': 'Certificate.pdf'}
        self.request('PUT', '/files/credential-file', json={'device_id': 'alice', 'filename': 'Certificate.pdf', 'content_type': 'application/pdf', 'data_base64': base64.b64encode(b'%PDF-1.4 test').decode()})
        self.request('PUT', '/profile', json={'device_id': 'alice', 'achievements': [entry]})
        self.assertEqual(self.client.get('/files/credential-file', params={'device_id': 'alice'}).status_code, 200)
        entry['attachment_name'] = None
        self.request('PUT', '/profile', json={'device_id': 'alice', 'achievements': [entry]})
        self.assertEqual(self.client.get('/files/credential-file', params={'device_id': 'alice'}).status_code, 404)
        self.assertEqual(self.request('GET', '/profile', params={'device_id': 'alice'})['achievements'][0]['title'], 'Credential')

    def test_generated_interview_answers_are_private_persistent_and_cascade(self):
        question = self.request('POST', '/interview/questions', json={'device_id': 'alice', 'question': 'Explain indexing', 'topic': 'Databases'})
        path = '/interview/questions/' + question['id'] + '/solution'
        self.request('PUT', path, json={'device_id': 'bob', 'answer': 'Generated explanation'})
        self.assertEqual(self.request('GET', '/interview/solutions', params={'device_id': 'alice'}), [])
        saved = self.request('GET', '/interview/solutions', params={'device_id': 'bob'})
        self.assertEqual(saved[0]['answer'], 'Generated explanation')
        self.assertIsNone(self.request('GET', '/interview/questions')[0]['answer'])
        self.request('PUT', path, json={'device_id': 'bob', 'answer': 'Updated generated explanation'})
        self.assertEqual(len(self.request('GET', '/interview/solutions', params={'device_id': 'bob'})), 1)
        self.assertEqual(self.client.put(path, json={'device_id': 'bob', 'answer': ' '}).status_code, 400)
        self.request('DELETE', '/profile', params={'device_id': 'alice'})
        self.assertEqual(self.request('GET', '/interview/solutions', params={'device_id': 'bob'}), [])

    def test_attachment_unicode_filename_and_header_safety(self):
        from urllib.parse import unquote
        payload = dict(device_id='alice', filename='प्रमाणपत्र.pdf', content_type='application/pdf',
                       data_base64=base64.b64encode(b'%PDF-1.4 original attachment').decode())
        self.request('PUT', '/files/unicode-certificate', json=payload)
        response = self.client.get('/files/unicode-certificate', params={'device_id': 'alice'})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.content, b'%PDF-1.4 original attachment')
        self.assertIn('प्रमाणपत्र.pdf', unquote(response.headers['content-disposition']))
        payload['filename'] = 'unsafe\r\nX-Injected: yes.pdf'
        self.assertEqual(self.client.put('/files/unsafe-name', json=payload).status_code, 400)

    def test_initial_feed_waits_for_completed_scrape(self):
        import asyncio
        import time
        self.request('GET', '/jobs')
        main.cache = main.JobsCache()
        first = Job(id='first-batch', company='First Company', platform='test', title='Software Engineer Intern', location='Bengaluru', apply_url='https://example.com/first')
        second = first.model_copy(update={'id': 'last-batch'})
        async def slow_scrape():
            await asyncio.sleep(0.2)
            self.assertEqual(main.cache.jobs, [], 'An in-progress batch must not be published')
            return {main._company_key(main.COMPANIES[0]): ([first, second], True)}
        with patch.object(main, 'scrape_all', slow_scrape):
            started = time.monotonic()
            result = self.request('GET', '/jobs')
            self.assertGreaterEqual(time.monotonic() - started, 0.18)
        self.assertEqual({job['id'] for job in result}, {'first-batch', 'last-batch'})
        self.assertFalse(main.cache.refreshing)
        self.assertGreater(main.cache.last_refreshed, 0)
        self.assertTrue(self.request('GET', '/companies')['cache_complete'])

    def test_completed_feed_survives_restart_and_failed_refresh(self):
        from app.job_feed_store import load_completed_feed
        self.request('GET', '/jobs')
        timestamp = main.cache.last_refreshed
        main.cache = main.JobsCache()
        self.client.portal.call(main.restore_completed_feed)
        self.assertEqual([job.id for job in main.cache.jobs], ['test-job'])
        self.assertAlmostEqual(main.cache.last_refreshed, timestamp, places=4)
        async def fail():
            raise RuntimeError('synthetic upstream outage')
        with patch.object(main, 'scrape_all', fail):
            self.client.portal.call(main.refresh_cache)
        self.assertEqual(self.request('GET', '/jobs')[0]['id'], 'test-job')
        self.assertAlmostEqual(load_completed_feed()[2], timestamp, places=4)
        if db.is_postgres():
            with db._connection() as connection:
                for role in ['anon', 'authenticated']:
                    self.assertFalse(connection.execute("SELECT has_table_privilege(?, 'job_feed_snapshot', 'SELECT') AS allowed", (role,)).fetchone()['allowed'])
                self.assertTrue(connection.execute("SELECT rowsecurity FROM pg_tables WHERE schemaname = current_schema() AND tablename = 'job_feed_snapshot'").fetchone()['rowsecurity'])

    def test_snapshot_write_failure_cannot_replace_published_feed(self):
        self.request('GET', '/jobs')
        timestamp = main.cache.last_refreshed
        changed = main.cache.jobs[0].model_copy(update={'id': 'not-committed'})
        async def fresh():
            return {main._company_key(main.COMPANIES[0]): ([changed], True)}
        with patch.object(main, 'scrape_all', fresh), patch.object(main, 'save_completed_feed', side_effect=RuntimeError('synthetic database outage')):
            self.client.portal.call(main.refresh_cache)
        self.assertEqual([job.id for job in main.cache.jobs], ['test-job'])
        self.assertAlmostEqual(main.cache.last_refreshed, timestamp, places=4)

    def test_successful_empty_feed_survives_restore(self):
        self.request('GET', '/jobs')
        async def empty():
            return {main._company_key(main.COMPANIES[0]): ([], True)}
        with patch.object(main, 'scrape_all', empty):
            self.client.portal.call(main.refresh_cache)
        main.cache = main.JobsCache()
        self.client.portal.call(main.restore_completed_feed)
        self.assertGreater(main.cache.last_refreshed, 0)
        self.assertEqual(self.request('GET', '/jobs'), [])

    def test_cold_start_failure_returns_retryable_error(self):
        async def fail():
            raise RuntimeError("simulated refresh failure")
        self.request('GET', '/jobs')
        main.cache = main.JobsCache()
        with patch.object(main, 'scrape_all', fail):
            response = self.client.get('/jobs')
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.headers['retry-after'], '30')

    def test_resume_source_upload_ownership_validation_and_cleanup(self):
        import io
        import zipfile
        from app import resumes as module
        content = b"%PDF-1.4\noriginal resume bytes\n%%EOF"
        payload = dict(device_id='alice', filename='HK_AMAZ.pdf', content_type='application/pdf',
                       data_base64=base64.b64encode(content).decode(), data={'title': 'HK_AMAZ'})
        path = '/resumes/upload-test/source'
        stored = self.request('PUT', path, json=payload)
        self.assertEqual(stored['data']['source_content_type'], 'application/pdf')
        downloaded = self.client.get(path, params={'device_id': 'alice'})
        self.assertEqual(downloaded.content, content)
        self.assertEqual(downloaded.headers['content-type'], 'application/pdf')
        self.assertEqual(self.client.get(path, params={'device_id': 'bob'}).status_code, 404)
        self.assertEqual(self.request('GET', '/resumes', params={'device_id': 'bob'}), [])
        # Saving master status/metadata must preserve the original bytes.
        self.request('PUT', '/resumes/upload-test', json={'device_id': 'alice', 'data': stored['data']})
        for changes, status in [({'data_base64': 'bad!'}, 400),
                                ({'data_base64': base64.b64encode(b'not a pdf').decode()}, 400),
                                ({'content_type': 'text/plain'}, 415),
                                ({'filename': 'bad\r\nname.pdf'}, 400)]:
            self.assertEqual(self.client.put(path, json=dict(payload, **changes)).status_code, status)
        with patch.object(module, 'MAX_SOURCE_BYTES', 4):
            self.assertEqual(self.client.put(path, json=payload).status_code, 413)
        self.assertEqual(self.client.get(path, params={'device_id': 'alice'}).content, content)
        self.request('DELETE', '/resumes/upload-test', params={'device_id': 'alice'})
        self.assertEqual(self.client.get(path, params={'device_id': 'alice'}).status_code, 404)
        user = db.get_or_create_user('alice')
        self.assertIsNone(db.get_resume_file(user['id'], 'upload-test'))
        # DOCX follows the same storage path; a renamed arbitrary ZIP is rejected.
        archive = io.BytesIO()
        with zipfile.ZipFile(archive, 'w') as z:
            z.writestr('[Content_Types].xml', '<Types/>')
            z.writestr('word/document.xml', '<document/>')
        payload.update(filename='Resume.docx', content_type=module.DOCX_TYPE,
                       data_base64=base64.b64encode(archive.getvalue()).decode())
        self.request('PUT', path, json=payload)
        self.request('DELETE', '/profile', params={'device_id': 'alice'})
        self.assertIsNone(db.get_resume_file(user['id'], 'upload-test'))

    def test_interview_contribute_upvote_save_and_validation(self):
        question = self.request('POST', '/interview/questions', json={'device_id': 'alice', 'question': 'How would you index this table?', 'topic': 'Databases', 'company': 'Test Company', 'answer': 'Measure queries, then add the appropriate index.'})
        path = '/interview/questions/' + question['id']
        self.assertTrue(self.request('POST', path + '/upvote', params={'device_id': 'bob'})['upvoted'])
        self.assertTrue(self.request('POST', path + '/save', params={'device_id': 'bob'})['saved'])
        values = self.request('GET', '/interview/questions', params={'device_id': 'bob', 'only_saved': True})
        self.assertEqual(values[0]['id'], question['id'])
        self.assertEqual(self.client.post('/interview/questions', json={'device_id': 'alice', 'question': 'Test', 'topic': 'Invalid'}).status_code, 400)


    def test_master_resume_skills_drive_matching_and_selection_is_atomic(self):
        self.request('PUT', '/profile', json={'device_id':'alice','career_stage':'Student','preferences':{'preferred_roles':['Software Engineering']}})
        before=self.request('GET','/recommendations',params={'device_id':'alice'})
        self.assertNotIn('Python', before['results'][0]['matched_skills'])
        self.request('PUT','/resumes/python',json={'device_id':'alice','data':{'id':'python','is_default':True,'analysis_version':1,'skills':['Python'],'experiences':[],'projects':[]}})
        after=self.request('GET','/recommendations',params={'device_id':'alice'})
        self.assertIn('Python',after['results'][0]['matched_skills'])
        self.assertNotIn('Python',self.request('GET','/recommendations',params={'device_id':'bob'})['results'][0]['matched_skills'])
        self.request('PUT','/resumes/swift',json={'device_id':'alice','data':{'id':'swift','is_default':True,'analysis_version':1,'skills':['Swift']}})
        values=self.request('GET','/resumes',params={'device_id':'alice'})
        self.assertEqual([x['id'] for x in values if x['data'].get('is_default')],['swift'])
        self.request('PUT','/resumes/python/default',json={'device_id':'alice'})
        values=self.request('GET','/resumes',params={'device_id':'alice'})
        self.assertEqual([x['id'] for x in values if x['data'].get('is_default')],['python'])
        self.assertEqual(self.client.put('/resumes/python/default',json={'device_id':'bob'}).status_code,404)

    def test_notification_reads_persist_and_are_account_scoped(self):
        post=self.request('POST','/community/discussions',json={'device_id':'alice','category':'General Discussion','title':'Read fixture','body':'A question'})
        self.request('POST','/community/discussions/'+post['id']+'/comments',json={'device_id':'bob','body':'A reply'})
        notices=self.request('GET','/community/notifications',params={'device_id':'alice'})
        identifier=notices[0]['id'];self.assertFalse(notices[0]['is_read'])
        self.request('PUT','/community/notifications/read',json={'device_id':'bob','ids':[identifier]})
        self.assertFalse(self.request('GET','/community/notifications',params={'device_id':'alice'})[0]['is_read'])
        self.request('PUT','/community/notifications/read',json={'device_id':'alice','ids':[identifier]})
        self.assertTrue(self.request('GET','/community/notifications',params={'device_id':'alice'})[0]['is_read'])
        db.init_db()
        self.assertTrue(self.request('GET','/community/notifications',params={'device_id':'alice'})[0]['is_read'])
        self.assertEqual(self.client.put('/community/notifications/read',json={'device_id':'alice','ids':['x'*201]}).status_code,400)

    def test_authenticated_deletion_outbox_retries_without_recreating_accounts(self):
        from app import auth, account_deletion
        from fastapi import HTTPException
        alice='11111111-1111-4111-8111-111111111111'
        bob='22222222-2222-4222-8222-222222222222'
        async def verify(token): return alice if token=='a' else bob
        with patch.dict(os.environ,{'ALINE_AUTH_MODE':'supabase','SUPABASE_SECRET_KEY':'fixture-secret'}), patch.object(auth,'fetch_user',verify):
            a={'Authorization':'Bearer a'}; b={'Authorization':'Bearer b'}
            self.request('PUT','/profile',headers=a,json={'device_id':bob,'name':'Alice'})
            self.request('PUT','/resumes/private',headers=a,json={'device_id':bob,'data':{'title':'Private'}})
            self.request('PUT','/profile',headers=b,json={'device_id':alice,'name':'Bob'})
            with patch.object(account_deletion,'delete_auth_user',side_effect=HTTPException(503,'simulated upstream outage')):
                self.assertEqual(self.client.delete('/profile',headers=a,params={'device_id':bob}).status_code,503)
            self.assertEqual(self.client.get('/profile',headers=a,params={'device_id':bob}).status_code,410)
            self.assertIn(alice,db.pending_account_deletions())
            with patch.object(account_deletion,'delete_auth_user') as remove_auth:
                self.request('DELETE','/profile',headers=a,params={'device_id':bob})
                remove_auth.assert_called_once_with(alice)
            self.assertNotIn(alice,db.pending_account_deletions())
            self.assertEqual(self.client.get('/profile',headers=a,params={'device_id':bob}).status_code,410)
            self.assertEqual(self.request('GET','/profile',headers=b,params={'device_id':alice})['name'],'Bob')
            with db._connection() as conn:
                self.assertIsNone(conn.execute('SELECT id FROM users WHERE device_id = ?',('supabase:'+alice,)).fetchone())


    def test_new_matching_opportunity_notifications_baseline_and_preferences(self):
        self.request('PUT','/profile',json={'device_id':'alice','skills':['Python'],'career_stage':'Student','preferences':{'preferred_roles':['Software Engineering'],'preferred_locations':['Bengaluru']}})
        self.request('GET','/recommendations',params={'device_id':'alice'})
        self.assertEqual(self.request('GET','/notifications/opportunities',params={'device_id':'alice'}),[])
        job=main.cache.jobs[0].model_copy(update={'id':'new-posting'})
        main.cache.jobs.append(job);main.cache.jobs_by_id[job.id]=job
        self.request('GET','/recommendations',params={'device_id':'alice'})
        notices=self.request('GET','/notifications/opportunities',params={'device_id':'alice'})
        self.assertEqual(len(notices),1);self.assertEqual(notices[0]['job']['id'],'new-posting')
        self.assertEqual(self.request('GET','/notifications/opportunities',params={'device_id':'bob'}),[])
        self.request('GET','/recommendations',params={'device_id':'alice'})
        self.assertEqual(len(self.request('GET','/notifications/opportunities',params={'device_id':'alice'})),1)
        self.request('PUT','/community/notifications/read',json={'device_id':'alice','ids':['new-posting']})
        self.assertTrue(self.request('GET','/notifications/opportunities',params={'device_id':'alice'})[0]['is_read'])
        self.request('PUT','/profile',json={'device_id':'alice','preferences':{'alerts_enabled':False,'preferred_roles':['Software Engineering']}})
        second=job.model_copy(update={'id':'muted-posting'});main.cache.jobs.append(second);main.cache.jobs_by_id[second.id]=second
        self.request('GET','/recommendations',params={'device_id':'alice'})
        self.assertEqual(len(self.request('GET','/notifications/opportunities',params={'device_id':'alice'})),1)

    def test_push_delivery_registration_isolation_and_no_private_text(self):
        import httpx
        from app import push
        token='a'*64
        settings={'APNS_ENABLED':'1','APNS_ENVIRONMENT':'sandbox','APNS_TEAM_ID':'TEAM123456','APNS_KEY_ID':'KEY1234567','APNS_PRIVATE_KEY':'fixture-only','APNS_TOPIC':'com.alineapp3.career'}
        with patch.dict(os.environ,settings):
            self.request('PUT','/push/devices',json={'device_id':'alice','token':token,'environment':'sandbox'})
            post=self.request('POST','/community/discussions',json={'device_id':'alice','category':'General Discussion','title':'Fixture','body':'Private discussion fixture'})
            self.request('POST','/community/discussions/'+post['id']+'/comments',json={'device_id':'bob','body':'Private reply text must not reach lock screen'})
            calls=[]
            def handler(request):
                calls.append(request)
                self.assertEqual(request.headers['apns-topic'],settings['APNS_TOPIC'])
                self.assertEqual(request.headers['authorization'],'bearer provider-fixture')
                self.assertEqual(request.headers['apns-push-type'],'alert')
                self.assertNotIn('Private reply',request.content.decode())
                self.assertEqual(json.loads(request.content)['account_id'],'alice')
                return httpx.Response(200)
            real_client=httpx.Client
            def factory(**kwargs): return real_client(transport=httpx.MockTransport(handler),**kwargs)
            with patch.object(push.httpx,'Client',factory),patch.object(push,'provider_token',return_value='provider-fixture'):
                push.deliver_pending();push.deliver_pending()
            self.assertEqual(len(calls),1)
            # A device logging into another account moves ownership and clears old receipts.
            self.request('PUT','/push/devices',json={'device_id':'bob','token':token,'environment':'sandbox'})
            self.request('DELETE','/push/devices',json={'device_id':'alice','token':token,'environment':'sandbox'})
            self.assertEqual(db.push_devices()[0]['user_id'],db.get_or_create_user('bob')['id'])
            self.assertEqual(db.push_delivery_state(token,'sandbox'),{})
            self.request('DELETE','/profile',params={'device_id':'bob'})
            self.assertEqual(db.push_devices(),[])
        with patch.dict(os.environ,{'APNS_ENABLED':'0'}):
            self.assertFalse(self.request('GET','/push/configuration')['configured'])
            self.assertEqual(self.client.put('/push/devices',json={'device_id':'alice','token':token,'environment':'sandbox'}).status_code,503)


if __name__ == '__main__':
    unittest.main()
