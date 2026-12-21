"""Disposable fixture server used by the Swift smoke tests; never deploy this file."""
import os
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'backend'))
os.environ['SEED_DEMO_QUESTIONS'] = '0'
os.environ.setdefault('SEED_INTERVIEW_CATALOG', '0')
os.environ['ALINE_AUTH_MODE'] = 'development'
from app import main
from app.schemas import Job
import uvicorn
job = Job(id='swift-job', company='Test Company', platform='test', title='Software Engineer Intern', location='Bengaluru, India', apply_url='https://example.com/apply/swift-job', extracted_skills=['Python'], description='Internship for a Python engineer', salary='INR 30,000/month')
async def scrape():
    return {main._company_key(main.COMPANIES[0]): ([job], True)}
main.scrape_all = scrape
# Auth contract fixtures: no real accounts, email delivery or external auth requests.
from fastapi import Request, HTTPException
import asyncio
import time
fixture_state = {'refreshes': 0, 'expired': False, 'slow_refresh': False, 'password_updated': False, 'auto_confirm': False}

def auth_user(email='tester@example.test'):
    return {'id': '22222222-2222-4222-8222-222222222222' if email == 'other@example.test' else '11111111-1111-4111-8111-111111111111',
            'email': email, 'user_metadata': {'full_name': 'Auth Tester'}}

def auth_tokens(email='tester@example.test', expired=False):
    user = auth_user(email)
    suffix = 'b' if email == 'other@example.test' else 'a'
    return {'access_token': 'fixture-access-' + suffix, 'refresh_token': 'fixture-refresh-' + suffix,
            'expires_at': time.time() + (-10 if expired else 3600), 'user': user}

@main.app.get('/__test_auth/settings')
async def auth_settings(): return {'external': {'email': True, 'google': False, 'apple': False}}

@main.app.post('/__test_auth/signup')
async def auth_signup(request: Request):
    data = await request.json()
    if fixture_state['auto_confirm']: return auth_tokens(data['email'])
    return auth_user(data['email'])

@main.app.post('/__test_auth/verify')
async def auth_verify(request: Request):
    data = await request.json()
    if data['token'] != '123456' or data['type'] not in {'signup', 'recovery'}:
        raise HTTPException(400, 'Invalid email verification code')
    return auth_tokens(data['email'])

@main.app.post('/__test_auth/token')
async def auth_token(request: Request):
    data = await request.json()
    grant = request.query_params.get('grant_type')
    if grant == 'password':
        if data.get('password') != 'fixture-password': raise HTTPException(400, 'Invalid login credentials')
        return auth_tokens(data['email'], fixture_state['expired'])
    if grant == 'refresh_token':
        fixture_state['refreshes'] += 1
        if fixture_state['slow_refresh']: await asyncio.sleep(0.2)
        token = data.get('refresh_token')
        if token not in {'fixture-refresh-a', 'fixture-refresh-b'}: raise HTTPException(400, 'Invalid refresh token')
        return auth_tokens('other@example.test' if token.endswith('-b') else 'tester@example.test')
    if grant == 'id_token':
        if data.get('provider') != 'apple' or data.get('id_token') != 'fixture-apple-token' or data.get('nonce') != 'fixture-nonce':
            raise HTTPException(400, 'Invalid Apple identity token')
        return auth_tokens()
    if grant == 'pkce' and data.get('auth_code') == 'fixture-code' and len(data.get('code_verifier', '')) >= 32:
        return auth_tokens()
    raise HTTPException(400, 'Invalid token request')

@main.app.post('/__test_auth/recover')
@main.app.post('/__test_auth/resend')
@main.app.post('/__test_auth/logout')
async def auth_noop(): return {}

@main.app.put('/__test_auth/user')
async def auth_password_update(request: Request):
    if request.headers.get('authorization') != 'Bearer fixture-access-a': raise HTTPException(401)
    fixture_state['password_updated'] = True
    return auth_user()

@main.app.get('/__test_auth/header')
async def auth_header(request: Request): return {'authenticated': request.headers.get('authorization', '').startswith('Bearer fixture-access-')}

@main.app.get('/__test_auth/stats')
async def auth_stats(): return fixture_state

@main.app.post('/__test_auth/scenario')
async def auth_scenario(request: Request):
    fixture_state.update(await request.json())
    return {}

# Isolated loading-gate scenarios. This fixture is never part of deployed app code.
from fastapi.responses import JSONResponse
preparation_fixture = {'delay': 0.0, 'fail': False, 'empty': False}

@main.app.post('/__test_preparation')
async def preparation_scenario(request: Request):
    preparation_fixture.update(await request.json())
    return {}

@main.app.middleware('http')
async def preparation_requests(request: Request, call_next):
    path = request.url.path
    if path == '/recommendations':
        await asyncio.sleep(float(preparation_fixture['delay']))
        if preparation_fixture['fail']:
            return JSONResponse({'detail': 'Synthetic recommendation failure'}, status_code=503)
    if path == '/jobs' and preparation_fixture['empty']:
        return JSONResponse([])
    return await call_next(request)

# Interview action latency/failure contracts; never included in the deployed Docker image.
question_fixture = {'delay': 0.0, 'fail': False, 'fail_after_commit': False, 'fail_reads': False}
question_requests = {'save': 0, 'upvote': 0, 'reads': 0}

@main.app.post('/__test_question_actions')
async def question_action_scenario(request: Request):
    values = await request.json()
    if values.pop('reset_counts', False):
        for key in question_requests: question_requests[key] = 0
    question_fixture.update(values)
    return {}

@main.app.get('/__test_question_actions')
async def question_action_stats():
    return question_requests

@main.app.middleware('http')
async def question_action_requests(request: Request, call_next):
    path = request.url.path
    if request.method == 'GET' and path == '/interview/questions':
        question_requests['reads'] += 1
        if question_fixture['fail_reads']:
            return JSONResponse({'detail': 'Synthetic question read failure'}, status_code=503)
    if request.method == 'POST' and path.startswith('/interview/questions/') and path.rsplit('/', 1)[-1] in {'save', 'upvote'}:
        action = path.rsplit('/', 1)[-1]
        question_requests[action] += 1
        await asyncio.sleep(float(question_fixture['delay']))
        if question_fixture['fail']:
            return JSONResponse({'detail': 'Synthetic question write failure'}, status_code=503)
        response = await call_next(request)
        if question_fixture['fail_after_commit']:
            return JSONResponse({'detail': 'Synthetic lost acknowledgement'}, status_code=503)
        return response
    return await call_next(request)

community_fixture = {'delay': 0.0, 'fail': False, 'read_delay': 0.0, 'fail_after_commit': False}
community_requests = {'writes': 0, 'detail_reads': 0, 'active_details': 0, 'max_active_details': 0}

@main.app.post('/__test_community_actions')
async def community_action_scenario(request: Request):
    values = await request.json()
    if values.pop('reset_counts', False):
        for key in community_requests: community_requests[key] = 0
    community_fixture.update(values)
    return {}

@main.app.get('/__test_community_actions')
async def community_action_stats(): return community_requests

@main.app.middleware('http')
async def community_action_requests(request: Request, call_next):
    path = request.url.path
    if request.method == 'GET' and path.startswith('/community/discussions/'):
        community_requests['detail_reads'] += 1
        community_requests['active_details'] += 1
        community_requests['max_active_details'] = max(community_requests['max_active_details'], community_requests['active_details'])
        try:
            await asyncio.sleep(float(community_fixture['read_delay']))
            return await call_next(request)
        finally: community_requests['active_details'] -= 1
    if request.method in {'POST', 'DELETE'} and (path.startswith('/community/') or path == '/feedback'):
        community_requests['writes'] += 1
        await asyncio.sleep(float(community_fixture['delay']))
        if community_fixture['fail']:
            return JSONResponse({'detail': 'Synthetic community write failure'}, status_code=503)
        response = await call_next(request)
        if community_fixture['fail_after_commit']:
            return JSONResponse({'detail': 'Synthetic lost community acknowledgement'}, status_code=503)
        return response
    return await call_next(request)

@main.app.get('/__test_community_reports')
async def community_report_count(device_id: str):
    from app import community_db as db
    user = db.get_or_create_user(device_id)
    with db._connection() as conn:
        row = conn.execute("SELECT COUNT(*) AS n FROM feedback WHERE user_id=? AND category='Community report'", (user['id'],)).fetchone()
    return {'count': row['n']}

if __name__ == '__main__':
    uvicorn.run(main.app, host='127.0.0.1', port=int(sys.argv[1]), log_level='warning')
