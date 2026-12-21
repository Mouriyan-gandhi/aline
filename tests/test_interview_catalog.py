"""Real HTTP/SQLite catalogue import, filtering and account-isolation contracts."""
import json
import os
from pathlib import Path
import unittest
from unittest.mock import patch

from test_integration import IntegrationTests as ContractBase
from app import community_db as db
from app.interview_catalog import CATALOG_PATH, OWNER, load_catalog, seed_interview_catalog


class InterviewCatalogTests(unittest.TestCase):
    setUp = ContractBase.setUp
    tearDown = ContractBase.tearDown
    request = ContractBase.request

    def seed(self, path=CATALOG_PATH):
        with patch.dict(os.environ, {'SEED_INTERVIEW_CATALOG':'1'}):
            return seed_interview_catalog(path)

    def test_catalogue_integrity_and_source_attribution(self):
        data,_ = load_catalog()
        self.assertEqual(len(data['entries']),124)
        self.assertEqual(self.seed(),124)
        questions = self.request('GET','/interview/questions')
        self.assertEqual(len(questions),124)
        self.assertEqual(len({q['id'] for q in questions}),124)
        for q in questions:
            self.assertEqual(q['source_id'],'kdn251/interviews')
            self.assertEqual(q['source_license'],'MIT')
            self.assertIn('Copyright (c) 2018 Kevin Naughton Jr.',q['answer'])
            self.assertIn(q['source_url'],q['answer'])
            self.assertIn('not verified current interview reports',q['approach'])
            self.assertFalse(q['is_mine'])
            self.assertEqual(q['upvotes_count'],0)
        self.assertEqual(self.seed(),0)
        self.assertEqual(self.request('GET','/community/discussions'),[])

    def test_shared_company_question_deduplicates_and_filters(self):
        self.seed()
        amazon = self.request('GET','/interview/questions',params={'companies':'Amazon'})
        airbnb = self.request('GET','/interview/questions',params={'companies':'Airbnb'})
        a = next(q for q in amazon if q['id'].endswith(':twosum'))
        b = next(q for q in airbnb if q['id'].endswith(':twosum'))
        self.assertEqual(a['id'],b['id'])
        self.assertEqual(len([q for q in self.request('GET','/interview/questions') if q['id']==a['id']]),1)
        self.assertEqual(self.request('GET','/interview/questions',params={'companies':'Ama'}),[])
        self.assertEqual(self.request('GET','/interview/questions',params={'topics':'Behavioral'}),[])
        self.assertEqual(self.request('GET','/interview/questions',params={'companies':'Wells Fargo'}),[])
        role = self.request('GET','/interview/questions',params={'roles':'Software Engineer'})
        self.assertEqual(len(role),124)

    def test_reimport_preserves_saves_votes_and_private_solutions(self):
        self.seed()
        qid='catalog:kdn251:twosum';base='/interview/questions/'+qid
        self.request('POST',base+'/save',params={'device_id':'alice'})
        self.request('POST',base+'/upvote',params={'device_id':'alice'})
        self.request('PUT',base+'/solution',json={'device_id':'alice','answer':'Private notes'})
        data=json.loads(CATALOG_PATH.read_text())
        entry=next(e for e in data['entries'] if e['id']==qid)
        entry['question']+='\nReview the index constraints.'
        path=Path(self.tmp.name)/'updated.json';path.write_text(json.dumps(data))
        self.assertEqual(self.seed(path),124)
        saved=self.request('GET','/interview/questions',params={'device_id':'alice','only_saved':True})
        self.assertEqual(len(saved),1);self.assertEqual(saved[0]['id'],qid)
        self.assertTrue(saved[0]['upvoted_by_me']);self.assertEqual(saved[0]['upvotes_count'],1)
        self.assertFalse(saved[0]['is_mine'])
        self.assertEqual(self.request('GET','/interview/questions',params={'device_id':'bob','only_saved':True}),[])
        private=self.request('GET','/interview/solutions',params={'device_id':'alice'})
        self.assertEqual(private[0]['answer'],'Private notes')
        self.assertEqual(self.request('GET','/interview/solutions',params={'device_id':'bob'}),[])

    def test_validation_rejects_bad_import_before_mutating_database(self):
        self.seed();before=self.request('GET','/interview/questions')
        data=json.loads(CATALOG_PATH.read_text());data['entries'][0]['answer']='Missing license'
        path=Path(self.tmp.name)/'invalid.json';path.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError,'attribution'):self.seed(path)
        self.assertEqual(self.request('GET','/interview/questions'),before)

    def test_user_contributions_survive_and_filter_alongside_catalogue(self):
        q=self.request('POST','/interview/questions',json={'device_id':'alice','question':'Explain a deployment rollback.','company':'Amazon','topic':'Core CS','answer':'Restore the previous tested version.'})
        self.seed()
        result=self.request('GET','/interview/questions',params={'companies':'Amazon'})
        own=next(v for v in result if v['id']==q['id'])
        self.assertIsNone(own['source_id']);self.assertEqual(own['answer'],q['answer'])
        self.assertEqual(len(self.request('GET','/interview/questions')),125)
        with db._connection() as conn:
            self.assertEqual(conn.execute('SELECT COUNT(*) AS n FROM interview_question_companies').fetchone()['n'],236)
            self.assertEqual(conn.execute('SELECT COUNT(*) AS n FROM interview_catalog_entries').fetchone()['n'],124)
            self.assertEqual(conn.execute('SELECT COUNT(*) AS n FROM users WHERE id = ?', (OWNER,)).fetchone()['n'],1)


def load_tests(loader, tests, pattern):
    return loader.loadTestsFromTestCase(InterviewCatalogTests)
