import { Script } from 'node:vm';
import { parseWorkspace, reviewerWorkspaceJs, workspaceMenu } from './reviewer-workspace';
describe('reviewer workspaces',()=>{
  it('recognizes every role-specific menu without letting modes choose arbitrary sections',()=>{
    for(const [mode,sections] of Object.entries(workspaceMenu)){
      for(const section of Object.keys(sections)) expect(parseWorkspace('/workspace/'+mode+'/'+section)).toMatchObject({mode,section});
    }
    for(const p of ['/workspace/control/users','/workspace/control/inspections','/workspace/inspector/imports','/workspace/admin/settings','/workspace/super-admin/organizations','/workspace/admin/inspections?page=1&page=2','/workspace/admin/inspections?scope=all','/workspace/admin/inspections?item=PRIVATE_ID']){
      expect(parseWorkspace(p)).toBeNull();
    }
    const ref='0a'.repeat(16);
    expect(parseWorkspace('/workspace/inspector/quality?org='+ref+'&page=2&status=submitted')).toMatchObject({org:ref,page:2,status:'submitted'});
    expect(parseWorkspace('/workspace/control/certificates?item='+ref)).toMatchObject({item:ref,page:0});
    expect(parseWorkspace('/workspace/control/certificates?item='+ref+'&status=revoked')).toBeNull();
    expect(()=>new Script(reviewerWorkspaceJs)).not.toThrow();
  });
});
