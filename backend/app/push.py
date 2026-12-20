"""APNs delivery through the existing web process, disabled until Apple keys are configured."""
import asyncio
import json
import os
import re
import time

import httpx
import jwt
from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field
from starlette.concurrency import run_in_threadpool
from app import community_db as db

router = APIRouter(prefix='/push', tags=['push'])
_provider_token = None
_provider_issued = 0


def configured():
    return os.environ.get('APNS_ENABLED') == '1' and all(os.environ.get(key) for key in ['APNS_TEAM_ID','APNS_KEY_ID','APNS_PRIVATE_KEY','APNS_TOPIC'])


class DeviceRequest(BaseModel):
    device_id: str = Field(min_length=1)
    token: str = Field(min_length=32, max_length=512, pattern=r'^[a-fA-F0-9]+$')
    environment: str = Field(pattern=r'^(sandbox|production)$')


@router.get('/configuration')
def configuration():
    return {'configured':bool(configured()), 'environment':os.environ.get('APNS_ENVIRONMENT','sandbox')}


@router.put('/devices')
def register(request: DeviceRequest):
    if not configured() or request.environment != os.environ.get('APNS_ENVIRONMENT','sandbox'):
        raise HTTPException(503,'Remote push is not configured for this build')
    user = db.get_or_create_user(request.device_id)
    db.register_push_device(user['id'],request.token.lower(),request.environment)
    return {'registered':True}


@router.delete('/devices')
def unregister(request: DeviceRequest):
    user = db.get_or_create_user(request.device_id)
    db.unregister_push_device(user['id'],request.token.lower(),request.environment)
    return {'removed':True}


def provider_token():
    global _provider_token, _provider_issued
    now = int(time.time())
    if _provider_token is None or now - _provider_issued >= 50 * 60:
        _provider_token = jwt.encode({'iss':os.environ['APNS_TEAM_ID'],'iat':now},
            os.environ['APNS_PRIVATE_KEY'].replace('\\n','\n'), algorithm='ES256', headers={'kid':os.environ['APNS_KEY_ID']})
        _provider_issued = now
    return _provider_token


def deliver_pending():
    if not configured(): return
    budget = 25
    with httpx.Client(http2=True, timeout=10) as client:
        for device in db.push_devices():
            preferences = json.loads(device['preferences']) if device['preferences'] else {}
            if preferences.get('alerts_enabled',True) is not True: continue
            if device['environment'] != os.environ.get('APNS_ENVIRONMENT','sandbox'): continue
            state = db.push_delivery_state(device['token'],device['environment'])
            read = db.read_notification_ids(device['user_id'])
            community = db.list_notifications(device['user_id'])
            opportunities = db.list_opportunity_notifications(device['user_id'])
            for event in community + opportunities:
                identifier = event['id']
                previous = state.get(identifier,{})
                if identifier in read or previous.get('delivered') or previous.get('attempts',0) >= 5: continue
                if event['created_at'] < device['registered_at']: continue
                kind = 'community' if 'post_id' in event else 'opportunity'
                # No private discussion/resume text is put onto a lock screen.
                payload = {'aps':{'alert':{'title':'Aline','body':'You have new community activity.' if kind == 'community' else 'A new matching opportunity is available.'},'sound':'default'},
                           'account_id':device['device_id'].removeprefix('supabase:'), 'kind':kind,
                           'notification_id':identifier, 'post_id':event.get('post_id'), 'job_id':identifier if kind == 'opportunity' else None}
                host = 'api.sandbox.push.apple.com' if device['environment'] == 'sandbox' else 'api.push.apple.com'
                if budget <= 0: return
                budget -= 1
                try:
                    response = client.post('https://'+host+'/3/device/'+device['token'],json=payload,headers={
                        'authorization':'bearer '+provider_token(),'apns-topic':os.environ['APNS_TOPIC'],
                        'apns-push-type':'alert','apns-priority':'10','apns-expiration':str(int(time.time())+3600)})
                    if response.status_code == 410:
                        db.unregister_push_device(device['user_id'],device['token'],device['environment']); break
                    db.record_push_attempt(device['token'],device['environment'],identifier,response.status_code == 200)
                    if response.status_code in {401,403,429}: return  # avoid a burst with invalid config/rate limits
                except httpx.HTTPError:
                    db.record_push_attempt(device['token'],device['environment'],identifier,False)


async def run_push_delivery():
    while True:
        try: await run_in_threadpool(deliver_pending)
        except Exception: pass  # retain bounded pending deliveries; never log credentials
        await asyncio.sleep(60)
