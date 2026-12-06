import json,os,urllib.request,hashlib,time
# Needs a Firebase test account: export SCW_TEST_EMAIL and SCW_TEST_PASSWORD before running.
EMAIL=os.environ['SCW_TEST_EMAIL']; PASSWORD=os.environ['SCW_TEST_PASSWORD']
KEY='AIzaSyA-0EHDIAMe-uF0coZ7SvsBBigyfrZF1EE'; P='https://firestore.googleapis.com/v1/projects/card-wallet-c992e/databases/(default)/documents'
def req(m,u,b=None,t=None):
    r=urllib.request.Request(u,data=json.dumps(b).encode() if b is not None else None,method=m,headers={'Content-Type':'application/json',**({'Authorization':'Bearer '+t} if t else {})})
    try: return 200,json.load(urllib.request.urlopen(r))
    except urllib.error.HTTPError as e: return e.code,json.loads(e.read() or b'{}')
_,a=req('POST','https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key='+KEY,{'email':EMAIL,'password':PASSWORD,'returnSecureToken':True})
t,uid=a['idToken'],a['localId']; h=hashlib.sha256(EMAIL.lower().encode()).hexdigest()
S=lambda v:{'stringValue':v}
print('dir write', req('PATCH',f'{P}/directory/{h}',{'fields':{'uid':S(uid),'pub':S('AAAA'),'updatedAt':{'integerValue':str(int(time.time()*1000))}}},t)[0])
print('dir wrong hash (expect 403)', req('PATCH',f'{P}/directory/{"0"*64}',{'fields':{'uid':S(uid),'pub':S('AAAA')}},t)[0])
print('dir get', req('GET',f'{P}/directory/{h}',None,t)[0])
print('dir list (expect 403)', req('GET',f'{P}/directory',None,t)[0])
print('keys write', req('PATCH',f'{P}/keys/{uid}',{'fields':{'pub':S('x')}},t)[0])
print('keys other (expect 403)', req('GET',f'{P}/keys/someoneelse',None,t)[0])
c,d=req('POST',f'{P}/shares',{'fields':{'from':S(uid),'to':S(uid),'mode':S('once'),'box':S('zz'),'epk':S('e'),'salt':S('s'),'createdAt':{'integerValue':'1'}}},t); print('share create',c)
q={'structuredQuery':{'from':[{'collectionId':'shares'}],'where':{'fieldFilter':{'field':{'fieldPath':'to'},'op':'EQUAL','value':S(uid)}}}}
c,r=req('POST',P+':runQuery',q,t); print('query to==me',c,len([x for x in r if 'document' in x]))
print('share forged from (expect 403)', req('POST',f'{P}/shares',{'fields':{'from':S('evil'),'to':S(uid),'mode':S('once'),'box':S('z')}},t)[0])
print('share update (expect 403)', req('PATCH',d['name'].replace('projects/','https://firestore.googleapis.com/v1/projects/'),{'fields':{'from':S(uid)}},t)[0])
print('share delete', req('DELETE','https://firestore.googleapis.com/v1/'+d['name'],None,t)[0])
for x in ['keys/'+uid,'directory/'+h]: req('DELETE',f'{P}/{x}',None,t)
