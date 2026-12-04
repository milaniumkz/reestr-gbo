// Fixtures simulating a reload DURING an inspection explicitly mark that tab.
// A saved draft alone must no longer force navigation when opening the site.
module.exports = async function seedActiveRecovery(page) {
  await page.addScriptTag({path:'web/inspection-recovery.js'});
  await page.evaluate(() => {
    const save = window.ersiInspectionRecovery.save;
    window.ersiInspectionRecovery.save = (owner, fields, files) => {
      const id = JSON.parse(fields).localDraftId;
      if (id) sessionStorage.setItem('ersi.active-inspection.v1', JSON.stringify({owner,draftId:id}));
      return save(owner, fields, files);
    };
  });
};
