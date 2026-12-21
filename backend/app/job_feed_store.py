"""One durable, completed public job-catalog snapshot; never a partial scrape."""
import json

from app.community_db import _connection
from app.schemas import Job


def load_completed_feed():
    with _connection() as connection:
        row = connection.execute("SELECT data, completed_at FROM job_feed_snapshot WHERE id = ?", ('current',)).fetchone()
    if row is None:
        return None
    data = json.loads(row['data'])
    if data.get('version') != 1:
        raise ValueError('Unsupported job snapshot format')
    company_jobs, failures = {}, {}
    for entry in data['companies']:
        key = tuple(entry['key'])
        if len(key) != 3:
            raise ValueError('Invalid company snapshot key')
        company_jobs[key] = [Job.model_validate(value) for value in entry['jobs']]
        failures[key] = int(entry.get('failures', 0))
    return company_jobs, failures, float(row['completed_at'])


def save_completed_feed(company_jobs, failures, completed_at):
    data = json.dumps({'version': 1, 'companies': [
        {'key': list(key), 'jobs': [job.model_dump(mode='json') for job in jobs], 'failures': failures.get(key, 0)}
        for key, jobs in company_jobs.items()
    ]}, separators=(',', ':'))
    with _connection() as connection:
        connection.execute('''INSERT INTO job_feed_snapshot (id, data, completed_at) VALUES (?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET data = excluded.data, completed_at = excluded.completed_at
            WHERE excluded.completed_at > job_feed_snapshot.completed_at''', ('current', data, completed_at))
