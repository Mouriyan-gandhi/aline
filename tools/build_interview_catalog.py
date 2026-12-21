"""Build a pinned MIT reference catalogue; never execute upstream repository code.

Usage: python tools/build_interview_catalog.py /path/to/reviewed/source
Build-only dependencies: tree-sitter, tree-sitter-java. Runtime has no new dependency.
Only company Java files are read. Upstream problem-statement comments are not copied.
"""
import hashlib
import json
from pathlib import Path
import re
import sys
from tree_sitter import Language, Parser
import tree_sitter_java

REVISION = '03fdcb2703ce72dc0606748733d0c13f09d41d21'
REPOSITORY = 'https://github.com/kdn251/interviews'
COMPANIES = {'adobe':'Adobe', 'airbnb':'Airbnb', 'amazon':'Amazon', 'apple':'Apple',
             'bloomberg':'Bloomberg', 'facebook':'Meta', 'google':'Google', 'linkedin':'LinkedIn',
             'microsoft':'Microsoft', 'palantir':'Palantir', 'snapchat':'Snapchat',
             'twitter':'X (Twitter)', 'uber':'Uber', 'yahoo':'Yahoo', 'yelp':'Yelp'}
ALIASES = {'BestTimeToBuyOrSellStock':'BestTimeToBuyAndSellStock'}
EXCLUDED = {'EncodeAndDecodeTinyURL':'Source counter resets and can reuse short keys.',
            'InsertDeleteGetRandomO1':'Source removes from the middle of ArrayList, violating the stated average O(1) requirement.'}

def strip_comments(text):
    # Preserve string and character literals: // inside URLs is not a comment.
    pattern = r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|//[^\n]*|/\*[\s\S]*?\*/'
    return re.sub(pattern, lambda m: '' if m.group().startswith(('//','/*')) else m.group(), text)

def build(source):
    target = Path(__file__).resolve().parents[1] / 'backend/catalog'
    prompts = dict(line.split('|',1) for line in (source/'prompts.txt').read_text().splitlines())
    license_text = (source/'LICENSE').read_text()
    if 'MIT License' not in license_text or '2018 Kevin Naughton Jr.' not in license_text:
        raise ValueError('Source license changed: review required')
    tree = json.loads((source/'kdn-tree.json').read_text())
    if tree['sha'] != REVISION or tree.get('truncated'):
        raise ValueError('Unreviewed or incomplete source revision')
    paths = sorted(x['path'] for x in tree['tree'] if x['path'].startswith('company/') and x['path'].endswith('.java'))
    parser = Parser(Language(tree_sitter_java.language()))
    groups, skipped = {}, []
    for path in paths:
        raw = (source/path).read_bytes()
        # Git blob hash pins the file itself, not just an untrusted local filename.
        blob_hash = hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()
        expected = next(x['sha'] for x in tree['tree'] if x['path']==path)
        if blob_hash != expected: raise ValueError('Source content mismatch: '+path)
        name = Path(path).stem
        if name in EXCLUDED:
            skipped.append({'path':path,'reason':EXCLUDED[name]});continue
        text = strip_comments(raw.decode()).strip()
        parsed = parser.parse(text.encode())
        if parsed.root_node.has_error:
            skipped.append({'path':path,'reason':'Java syntax errors in upstream source.'});continue
        if not re.search(r'\b(class|interface)\s+\w+',text):
            skipped.append({'path':path,'reason':'No Java reference implementation.'});continue
        key = ALIASES.get(name,name)
        group = groups.setdefault(key, {'files':[], 'variants':[]})
        group['files'].append({'company':COMPANIES[path.split('/')[1]], 'path':path, 'blob_sha':expected})
        group['variants'].append((path,text))
    entries = []
    for key,group in sorted(groups.items()):
        path,code = group['variants'][0]
        title = re.sub(r'(?<=[a-z0-9])(?=[A-Z])',' ',key)
        company_names = sorted({f['company'] for f in group['files']})
        source_url = REPOSITORY+'/blob/'+REVISION+'/'+path
        entries.append({
            'id':'catalog:kdn251:'+key.lower(), 'key':key, 'title':title,
            'question':title+'\n\n'+prompts[key], 'company':' · '.join(company_names),
            'companies':company_names, 'role':'Software Engineer', 'topic':'Array & DSA',
            'difficulty':'General', 'hint':None,
            'approach':('Java reference implementation from Kevin Naughton Jr.’s Interviews repository. '
                        'Company groupings are historical repository labels, not verified current interview reports. '
                        'Software Engineer is Aline’s practice category; the source does not specify interview roles. '
                        'Online-judge helper types or APIs may be required.\n\nSource: '+source_url),
            'answer':'Java reference implementation\n\n'+code+'\n\nSource: '+source_url+'\n\n'+license_text,
            'source_id':'kdn251/interviews', 'source_url':source_url, 'source_revision':REVISION,
            'source_license':'MIT', 'source_files':group['files']
        })
    target.mkdir(parents=True,exist_ok=True)
    document = {'format_version':1,'repository':REPOSITORY,'revision':REVISION,'license':'MIT',
                'license_text':license_text,'description_policy':'Aline-authored prompts; upstream statement comments omitted.',
                'entries':entries,'excluded':skipped}
    (target/'interviews.json').write_text(json.dumps(document,ensure_ascii=False,indent=2)+'\n')
    (target/'LICENSE-kdn251-interviews.txt').write_text(license_text)
    (target/'prompts.txt').write_text((source/'prompts.txt').read_text())
    print(json.dumps({'exercises':len(entries),'company_associations':sum(len(e['companies']) for e in entries),
                      'companies':len({c for e in entries for c in e['companies']}),'excluded_files':len(skipped)}))
    for s in skipped: print(s)

if __name__=='__main__':build(Path(sys.argv[1]))
