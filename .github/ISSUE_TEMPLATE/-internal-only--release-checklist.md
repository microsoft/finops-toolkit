---
name: '(Internal only) Release checklist'
about: List of tasks needed to ship a new FinOps toolkit release
title: "\U0001F4CB Mmmm yyyy (v#.#) release checklist"
labels: "Skill: Deployment, Type: Release \U0001F680"
assignees: ''
---

Complete the following tasks to publish a monthly release.

<!--
Status icons:
🔜 Not started
🔄️ In progress
✅ Completed
-->

## 🔄️ Monthly updates

- ❌ Update open data files ([learn more](https://github.com/microsoft/finops-toolkit/tree/dev/src/open-data)).
  - ❌ AI meters
    1. Download the current Microsoft Customer Agreement price sheet to a folder outside the repo.
    2. Run `<root>/src/scripts/Update-AiMeters.ps1 -PricesheetPath <zip>`
    3. Review the summary and the diff.
    4. Check the new rows for private-offer or organization names.
    5. Run `AiMetersData.Tests.ps1`
    6. Document the added meters in the changelog.
    7. Publish a PR for updates
  - ❌ Pricing units
    1. Run the extraction query.
    2. Replace the contents of the corresponding [open data](https://github.com/microsoft/finops-toolkit/tree/dev/src/open-data) files.
    3. Compare changes and revert any invalid updates.
    4. Re-gen and test PowerShell function: `<root>/src/scripts/Build-OpenData.ps1 -PowerShell -Test`
    5. Review changes and revert unrelated files or unintended changes.
    6. Document the added/updated rows in the changelog.
    7. Publish a PR for updates
  - ❌ Regions
    1. Run the extraction query.
    2. Replace the contents of the corresponding [open data](https://github.com/microsoft/finops-toolkit/tree/dev/src/open-data) files.
    3. Compare changes and revert any invalid updates.
    4. Re-gen and test PowerShell function: `<root>/src/scripts/Build-OpenData.ps1 -PowerShell -Test`
    5. Review changes and revert unrelated files or unintended changes.
    6. Document the added/updated rows in the changelog.
    7. Publish a PR for updates
  - ❌ Services
    1. Run the extraction query.
    2. Replace the contents of the corresponding [open data](https://github.com/microsoft/finops-toolkit/tree/dev/src/open-data) files.
    3. Compare changes and revert any invalid updates.
    4. Re-gen and test PowerShell function: `<root>/src/scripts/Build-OpenData.ps1 -PowerShell -Test`
    5. Review changes and revert unrelated files or unintended changes.
    6. Document the added/updated rows in the changelog.
    7. Publish a PR for updates
  - ❌ Resource types
    1. Generate ResourceTypes.json: `<root>/src/scripts/Build-OpenData.ps1 ResourceTypes -Json`
    2. Review changes and revert unrelated files or unintended changes.
       - Consider automating any of the reverted checks to streamline the process next time.
    3. Generate ResourceTypes.csv: `<root>/src/scripts/Build-OpenData.ps1 ResourceTypes -Csv`
    4. Review changes and revert unrelated files or unintended changes.
    5. Document the added/updated rows in the changelog.
    6. Publish a PR for updates
  - ❌ Update FinOps hubs KQL functions: `<root>/src/scripts/Build-OpenData.ps1 -Hubs`
  - ❌ Re-gen internal PowerShell functions: `<root>/src/scripts/Build-OpenData.ps1 -PowerShell -Test`
  - ❌ Consider automating this process in [Build-OpenData](https://github.com/microsoft/finops-toolkit/tree/dev/src/scripts/Build-OpenData.ps1).
- [ ] Update Bicep CLI ([docs](https://learn.microsoft.com/azure/azure-resource-manager/bicep/install#azure-cli)): `az bicep upgrade`

---

## 🔜 Core features

- [ ] <!-- release:core --> Run the `/release` command in Claude Code (or run `Start-Release.ps1` and complete the following manually).
  - Create or find the release tracking issue.
  - Bump the version number (strip prerelease label): `Update-Version.ps1 -Version {x.y.z}`
  - Update commitment discount eligibility data: `Update-CommitmentDiscountEligibility.ps1`
  - Update Bicep CLI: `az bicep upgrade`
  - Create milestones for next 2 releases if they don't exist.
  - Create a release prep branch from `origin/dev`.
  - Build templates: `Build-Toolkit.ps1`
  - Run tests: `Test-PowerShell.ps1 -Unit -Lint -Integration`
  - Triage milestone issues/PRs and PRs without a milestone (keep, push, or skip).
  - Triage untriaged issues (items with "Needs: Triage 🔍" label).
  - Review changelog against coding guidelines and fix issues.
  - If adding a new tool:
    - Update the [marketing site landing page](https://github.com/microsoft/finops-toolkit/tree/dev/docs/README.md).
    - Add a new page the [marketing site](https://github.com/microsoft/finops-toolkit/tree/dev/docs).
    - Add an overview page in [MS Learn documentation](https://github.com/microsoft/finops-toolkit/tree/dev/docs-mslearn/toolkit).
    - Update the [MS Learn menu to add new page(s)](https://github.com/microsoft/finops-toolkit/tree/dev/docs-mslearn/TOC.yml).
    - Add the new tool's tech lead to the [Advisor council doc](https://github.com/microsoft/finops-toolkit/tree/dev/docs-wiki/Advisory-council.md).
  - Update what's new blurbs in `/docs/` marketing pages.
  - Update FTK survey IDs: handled by `Update-Version.ps1`.
  - Review and update FinOps hubs documentation (upgrade guide, data model, data processing, compatibility).
  - Commit and push changes to the prep branch.
- [ ] Submit PRs for issues that can be resolved.
- [ ] Complete [open PRs](https://github.com/microsoft/finops-toolkit/pulls) that are ready to be resolved.
- [ ] Review remaining [milestone](https://github.com/microsoft/finops-toolkit/milestones) issues and PRs. Move any stragglers that won't make the release.
- [ ] Update feature branches and confirm if they're ready for release.
  - [ ] Confirm there are no pending changes in `dev`: `cd "<root>" && git checkout dev && git status`
  - [ ] Auto-merge feature branch with `dev`: `<root>/src/scripts/Merge-DevBranch.ps1 *`
  - ❌ Manually update remaining feature branches: `<root>/src/scripts/Merge-DevBranch.ps1 features/<name>`
- [ ] Build and deploy templates: `<root>/src/scripts/Build-Toolkit.ps1`.
- [ ] Confirm all tests pass: `<root>/src/scripts/Test-PowerShell.ps1 -Unit -Integration`.
- [ ] Confirm if all features are code complete and not missing any functionality required for release.
  > _Once in `dev`, the feature is considered part of the next release and can be pushed out at any time. Any broken features will be reverted._
- [ ] Confirm new or updated functionality is documented in the [marketing site](https://github.com/microsoft/finops-toolkit/blob/dev/docs) and [MS Learn documentation](https://github.com/microsoft/finops-toolkit/tree/dev/docs-mslearn/toolkit).
- [ ] Merge any feature branches that are ready to `dev`.
  - Create a PR to merge the feature branch into `dev`.
  - Follow the normal PR process to merge the PR.

---

## 🔜 Finalize release

- [ ] <!-- release:finalize --> Run the `/release` command again in Claude Code (or complete the following manually).
  - Review the [changelog](../docs/_resources/changelog.md) to ensure it encapsulates all changes.
    - Move all released changes to an official numbered version section.
    - If there are committed changes in a feature branch that you want to mention, add them to an "Unreleased" section.
  - Update the version: `<root>/src/scripts/Update-Version.ps1 [-Major|Minor|Patch]`
  - Build all toolkit templates and resolve any issues: `<root>/src/scripts/Build-Toolkit`
    > _This step is optional, but can catch issues earlier. You can also add the `-Build` parameter to the publish command in the next step._
  - Ensure all tests pass: `<root>/src/scripts/Test-PowerShell -Unit -Integration`
- [ ] <!-- release:package --> Package all release files: `<root>/src/scripts/Package-Toolkit.ps1 -Build -CopyFiles` script
  > _Package from the release prep branch; don't wait for the merge to main. Commit and push the generated `docs/deploy` files to the prep branch. To get files ready early, create a draft GitHub release and upload the files from `release/`; add PowerBI-demo.zip when this step finishes._
- [ ] Confirm the data source saved in the Power BI semantic models points at the current demo hub.
- [ ] Make sure the demo hub is on this release and has current data: `<root>/src/scripts/Deploy-Demo.ps1`
  - It deploys or updates the hub and waits until data is ingested, so Power BI can be packaged right after.
- [ ] <!-- release:powerbi --> Package Power BI files on Windows: `<root>/src/scripts/Package-PowerBI.ps1 -Unattended`
  > _Builds, saves demo PBIX files with Power BI Desktop, validates, and packages. Takes about an hour. Don't use the mouse or keyboard while it runs. If it stops because the reports were built from a test open data URL, rerun once with `-Build`._
  >
  > _First, sign in to Power BI Desktop and refresh one demo project by hand so the data source credentials are stored and, if your tenant uses sensitivity labels, the "Public" label is available. The "Public" label is only needed when sensitivity labels are enabled. The command can't sign in or answer a credential prompt._
  - If a report can't be saved automatically, the command names the step that failed and saves a screenshot. Save that report by hand, then rerun the command:
    - Run `Package-PowerBI.ps1 -Open` to open the projects that need to be saved.
    - Refresh the report, select **File** > **Save as**, keep the `<root>/release/pbix` folder, change the file type to PBIX, and set the sensitivity to "Public" (only if sensitivity labels are enabled).
    > _Queries are already trimmed and the Get started page is already selected. There is nothing else to change._
  - [ ] Confirm all 3 files were created: PowerBI-kql.zip, PowerBI-storage.zip, and PowerBI-demo.zip.
- [ ] Check the docs for broken links:
  - Create a personal fork of the main repo.
  - If you already have one, update it to the latest.
  - Enable GitHub pages in your fork to use the `dev` branch `docs` folder.
  - Verify the `pages build and deployment` action completes successfully.
  - Open a dead link checker (e.g., [deadlinkchecker.com](https://www.deadlinkchecker.com/website-dead-link-checker.asp)) and check `https://{your-username}.github.io/finops-toolkit`.
    - Ignore **link/href** errors for new pages that have not been released in the official `main` branch.
    - Ignore any **Download** errors for the new release or any new files that haven't been released in the official `main` branch.
    - Ignore the **Full changelog** error for the new release, which hasn't been released in the official `main` branch.
    - Ignore the 403 error for learn.finops.org.
    - Ignore any 429 errors from GitHub. These are caused due to all the contributor links that are checked.
  - Fix any broken links, push changes, and rerun the tool.

---

## 🔜 Publish release

> _Run the `Publish-Toolkit.ps1` commands from the `<root>/src/scripts` folder. The script calls other scripts in that folder by relative path._

- [ ] Publish the PowerShell module by running the [Publish PowerShell action](https://github.com/microsoft/finops-toolkit/actions/workflows/publish.yml).
- [ ] Submit PR to publish docs to the Microsoft Docs repo.
  - [ ] Update your fork and local clone (main branch) of the Microsoft Docs repo.
  - [ ] Publish a PR:
    - Start PR: `<root>/src/scripts/Publish-Toolkit.ps1 "docs" -Commit`
    - Complete PR template requirements and set the name to `FinOps toolkit v#.# doc updates`.
    - Review the code that's changed in the PR, verify that the changelog covers everything, and update as needed.
    - If you make changes, re-publish without committing: `<root>/src/scripts/Publish-Toolkit.ps1 "docs" -Build`
    - Switch to the target repo folder and verify your changes were applied correctly.
    - Commit and push your changes.
    - Return to the PR URL and publish the PR.
- [ ] Submit PRs to publish bicep modules in the Bicep Registry.
  - [ ] Update your fork and local clone of the Bicep Registry.
    > _Make sure you're in the main branch of the target repo when publishing a new template. If in another folder, the script will assume you're updating that branch and not create a new one._
  - [ ] Publish the scheduled actions bicep modules:
    - Start PR: `<root>/src/scripts/Publish-Toolkit.ps1 "scheduledactions" -Commit`
    - Complete PR template requirements and set the name to `FinOps toolkit v#.# – scheduledactions`.
    - Review the code that's changed in the PR, verify that the changelog covers everything, and update as needed.
    - If you make changes, re-publish without committing: `<root>/src/scripts/Publish-Toolkit.ps1 "scheduledactions" -Build`
    - Switch to the target repo folder and verify your changes were applied correctly.
    - Commit and push your changes.
    - Return to the PR URL and publish the PR.
- [ ] Submit PRs to publish templates to the Azure Quickstart Templates repo.
  - [ ] Update your fork and local clone of the Azure Quickstart Templates.
    > _Make sure you're in the master branch of the target repo when publishing a new template. If in another folder, the script will assume you're updating that branch and not create a new one._
  - [ ] Deploy each template from `<root>/release/<template>/azuredeploy.json` to a test resource group in any subscription. Note the deployment name and the correlation ID.
    > _The repo rejects a changed template unless `metadata.json` names a successful deployment of it. Its CI checks the deployment in the Azure deployment logs by correlation ID, so it doesn't need to run in an Azure Quickstart Templates subscription. Get the correlation ID with `az deployment group show --resource-group <rg> --name <deployment> --query properties.correlationId --output tsv`._
  - [ ] Publish a FinOps hub PR:
    - Start PR: `<root>/src/scripts/Publish-Toolkit.ps1 "finops-hub" -Commit -DeploymentName <deployment> -CorrelationId <id>`
    - Complete PR template requirements and set the name to `FinOps toolkit v#.# – FinOps hub`.
    - Review the code that's changed in the PR, verify that the changelog covers everything, and update as needed.
    - If you make changes, re-publish without committing: `<root>/src/scripts/Publish-Toolkit.ps1 "finops-hub" -Build -DeploymentName <deployment> -CorrelationId <id>`
      > _If the template changed, deploy it again first and use the new deployment name and correlation ID. Otherwise, `metadata.json` keeps the old test deployment and the repo rejects the PR._
    - Switch to the target repo folder and verify your changes were applied correctly.
    - Commit and push your changes.
    - Return to the PR URL and publish the PR.
  - [ ] Publish a governance workbook PR:
    - Start PR: `<root>/src/scripts/Publish-Toolkit.ps1 "governance-workbook" -Commit -DeploymentName <deployment> -CorrelationId <id>`
    - Complete PR template requirements and set the name to `FinOps toolkit v#.# – Governance workbook`.
    - Review the code that's changed in the PR, verify that the changelog covers everything, and update as needed.
    - If you make changes, re-publish without committing: `<root>/src/scripts/Publish-Toolkit.ps1 "governance-workbook" -Build -DeploymentName <deployment> -CorrelationId <id>`
      > _If the template changed, deploy it again first and use the new deployment name and correlation ID. Otherwise, `metadata.json` keeps the old test deployment and the repo rejects the PR._
    - Switch to the target repo folder and verify your changes were applied correctly.
    - Commit and push your changes.
    - Return to the PR URL and publish the PR.
  - [ ] Publish a optimization workbook PR:
    - Start PR: `<root>/src/scripts/Publish-Toolkit.ps1 "optimization-workbook" -Commit -DeploymentName <deployment> -CorrelationId <id>`
    - Complete PR template requirements and set the name to `FinOps toolkit v#.# – Optimization workbook`.
    - Review the code that's changed in the PR, verify that the changelog covers everything, and update as needed.
    - If you make changes, re-publish without committing: `<root>/src/scripts/Publish-Toolkit.ps1 "optimization-workbook" -Build -DeploymentName <deployment> -CorrelationId <id>`
      > _If the template changed, deploy it again first and use the new deployment name and correlation ID. Otherwise, `metadata.json` keeps the old test deployment and the repo rejects the PR._
    - Switch to the target repo folder and verify your changes were applied correctly.
    - Commit and push your changes.
    - Return to the PR URL and publish the PR.
- [ ] Submit PR to update the Azure Advisor Cost Optimization workbook in the Application Insights Workbooks repo.
  > _This is the copy of the optimization workbook that Azure Advisor shows in the Azure portal._
  - Update your fork and local clone (master branch) of the [Application Insights Workbooks repo](https://github.com/microsoft/Application-Insights-Workbooks).
  - Check the [history of the Cost Optimization folder](https://github.com/microsoft/Application-Insights-Workbooks/commits/master/Workbooks/Azure%20Advisor/Cost%20Optimization) for changes made only in that repo since the last release. Port them to `<root>/src/workbooks/optimization` first, because publishing overwrites them.
  - Start PR: `<root>/src/scripts/Publish-Toolkit.ps1 "advisor-workbook" -Commit`
  - Complete PR template requirements and set the name to `FinOps toolkit v#.# – Cost Optimization workbook`.
  - The command only replaces workbooks that the repo already has. If it reports a skipped file, add that file by hand only if it's a new workbook.
  - Return to the PR URL and publish the PR.
- [ ] Check back after 1 hour to see if there any failed checks across all PRs:
  - [AQT](https://github.com/Azure/azure-quickstart-templates/pulls?q=is%3Apr+is%3Aopen+finops)
  - [Advisor workbook](https://github.com/microsoft/Application-Insights-Workbooks/pulls?q=is%3Apr+is%3Aopen+finops)
  - If there are errors, click the Details link to understand what needs to be fixed.
  - Fix any issues in the FinOps toolkit codebase (not in the target repo).
  - Repeat publishing steps until all issues have been resolved.
- [ ] Check back after 2-3 days to see if all your PRs were merged:
  - [AQT](https://github.com/Azure/azure-quickstart-templates/pulls?q=is%3Apr+is%3Aopen+finops)
  - [Advisor workbook](https://github.com/microsoft/Application-Insights-Workbooks/pulls?q=is%3Apr+is%3Aopen+finops)
  > _Bicep Registry and Azure Quickstart Template repos are manually reviewed and closed 2-3x per week. If you don't see an update, contact the ARM team. The Docs repo is partially typically reviewed within a few hours but they may request blocking changes._
- [ ] Merge to main: run the [Release PR workflow](https://github.com/microsoft/finops-toolkit/actions/workflows/release-pr.yml) or `/release`. After code owner approval, add the `Status: 🤖 Autopilot` label to the PR it opens. The [Release auto-merge workflow](https://github.com/microsoft/finops-toolkit/actions/workflows/release-automerge.yml) merges it with a merge commit (never squash or rebase). The PR body lists the manual steps.
  > _Do not run `Merge-DevBranch.ps1 main`. It pushes directly to `main`, which is protected._
- [ ] Update the [milestone](https://github.com/microsoft/finops-toolkit/milestones).
  - Review all issues in the milestone, move anything that needs to be pushed, and close any completed items.
  - Close the milestone when all issues have been closed or moved.
- [ ] Verify [documentation](https://aka.ms/finops/toolkit) updated correctly.
  > _The documentation site may take 5 minutes to update after the merge is committed. If not updated, look at [GitHub actions](https://github.com/microsoft/finops-toolkit/actions/workflows/pages/pages-build-deployment) to see if there are any failures._
- [ ] Tag and publish a [new release](https://github.com/microsoft/finops-toolkit/releases/new):
  - [ ] Create a tag on publish using the "vX.X" format.
  - [ ] Set the **Target** to `main`.
  - [ ] Set the **Previous tag** to the previous release tag.
  - [ ] Set the name to `Mmm yyyy (v#.#)`.
  - [ ] Copy the body from the [previous release](https://github.com/microsoft/finops-toolkit/releases) to use as a template.
  - [ ] Change the "New in" header to use the new version number.
  - [ ] Summarize changes from the changelog in the **New in** and **Updated** sections.
    - Simplify to only include one line per tool.
    - Each tool should be linked to its doc page.
    - Don't link features to their respective pages (e.g., PowerShell commands).
    - Don't list every small change. Use "various bug fixes and improvements" to keep it simple.
  - [ ] Update the list of direct and indirect contributors.
    - Use the "Generate release notes" feature to get a list of all code contributors.
    - Carefully review the list to ensure everyone is covered since feature branch PRs get merged, which can hide contributors.
    - If they made a code change, add them to the contributor list.
    - If they filed an issue, reviewed a PR, or participated in on- or offline discussions, add them to the list of supporters.
  - [ ] Update the discussion and changelog links in the footer. Keep the blog and download links commented out.
  - [ ] Upload all files from the release folder:
    - ZIP files for templates like hubs and workbooks.
    - Power BI PBIX and PBIT files.
    - Open data CSV and JSON files.
    - ZIP file for sample data files.
    - **DO NOT** copy Bicep, PowerShell, PBIP, or image files.
- [ ] Update the related discussion with the same text as the release.
- [ ] Update all issues to `Status: Released`.

---

## 🔜 Announcements

- [ ] Publish release announcement on the [FinOps blog](https://aka.ms/finops/blog)
  - [ ] Set the blog link in the release footer to the URL of the post and uncomment it. Keep the download link commented out because it only points at the release page.
- [ ] Share on LinkedIn
- [ ] Share on Twitter/X
- [ ] Share on Azure Updates (TBD)
- [ ] Share on Engage (Azure Connection Program)
- [ ] Share on F2 Slack in the `#microsoft-cloud` channel. Link the blog post and list the top changes from its introduction.

---

## 🔜 Post-release clean-up

- [ ] <!-- update-version:post --> Run the `/update-version` command in Claude Code (or complete the following manually):
  - Bump version to next major with dev label: `<root>/src/scripts/Update-Version.ps1 -Major -Label dev`
  - Update integration test: add released version to `$expected`, bump `$plannedRelease` in `src/powershell/Tests/Integration/Toolkit.Tests.ps1`.
  - Add changelog placeholder for the next release in `docs-mslearn/toolkit/changelog.md`.
  - Merge dev into all feature branches: `<root>/src/scripts/Merge-DevBranch.ps1 *`
- [ ] Copy any additional code from the following branches and delete them:
  - [ ] features/hack24
  - [ ] features/hourly

<br>
