# Nexus Mods uploads

[upload-nexus-mods.yml](../.github/workflows/upload-nexus-mods.yml) adds each release's zip to a mod's Nexus Mods page as a new version of
one file, with the version's lines from `changes.json` as the file description and the mod's changelog entry. It runs after the GitHub
release is published, so a failed upload never holds back GitHub or the Workshop. It does not change the Nexus page's description or
pictures.

Each repository opts in on its own, with its own author's key. A repository without `NEXUS_FILE_ID` has no Nexus job; one without the
key runs a job that uploads nothing and passes. Never set these at the organization level: the key uploads as its owner.

## Turn it on for a mod

1. On Nexus Mods, create the mod's page and upload its first file by hand (a release zip). The workflow only adds versions to an existing
   file.
2. On the mod page's **Files** tab, open the file's **Advanced** and note its **File ID** and the **Unique Mod ID** (the long number, not the
   one in the page's address).
3. Create an API key at <https://www.nexusmods.com/settings/api-keys>.
4. In the GitHub repository, **Settings** > **Environments** > **New environment**, name it `nexus-mods`:
   - **Deployment branches and tags**: **Selected branches and tags**; add the branch rule `release` and the tag rule `<slug>-v*`
     (e.g. `work-bars-v*`).
   - **Environment secrets** > **Add environment secret**: `NEXUS_API_KEY`, the key from step 3.
5. **Settings** > **Secrets and variables** > **Actions** > **Variables** > **New repository variable**: `NEXUS_FILE_ID` and
   `NEXUS_MOD_ID`, the IDs from step 2. Repository variables, not the environment's: the release workflow decides whether to run the
   upload before the environment loads, so with the IDs only on `nexus-mods` it skips it.
6. A mod repo made from MeitouModTemplate has a manual **Check Nexus setup** workflow (Actions tab) that checks the above without
   uploading.

The next merge into `release` that bumps the version uploads it. Mods that ship other authors' assets need their permission for Nexus too.

To opt out, delete the `NEXUS_FILE_ID` variable (no job) or the `NEXUS_API_KEY` secret (a job that uploads nothing).

## The caller job

A mod's `release.yml` calls it after its `release` job, at the same GutenStructure commit:

```yaml
  nexus:
    needs: release
    if: needs.release.outputs.skipped != 'true' && vars.NEXUS_FILE_ID != ''
    permissions:
      contents: read
    uses: TheIvoryDisaster/GutenStructure/.github/workflows/upload-nexus-mods.yml@<commit>
    with:
      mod-folder: WorkBars
      slug: work-bars
      tag: ${{ needs.release.outputs.tag }}
      file-id: ${{ vars.NEXUS_FILE_ID }}
      mod-id: ${{ vars.NEXUS_MOD_ID }}
    secrets:
      NEXUS_API_KEY: ${{ secrets.NEXUS_API_KEY }}
```

Pass only `NEXUS_API_KEY`, never `secrets: inherit`. A reusable workflow sees no secret its caller does not name, environment secrets
included: without the line the upload job runs in `nexus-mods` and still finds no key. The value comes from that environment, since the
caller's own job has none.
