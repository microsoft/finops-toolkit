<!-- markdownlint-disable MD041 -->

The following outlines the release process after all work is completed and merging a feature brach to `dev` for the next release or when merging `dev` to `main` for a public release.

On this page:

- [🌿 Promoting a feature branch](#-promoting-a-feature-branch)
- [🤖 Automated release PR](#-automated-release-pr)
- [🚀 Publishing an official release](#-publishing-an-official-release)
- [📜 Changelog guidance](#-changelog-guidance)

---

## 🌿 Promoting a feature branch

When a feature branch is code-complete, it can be merged into `dev`. Before proceeding, ensure the following requirements have been met:

1. All tests pass.
   > _The PR will be blocked if they don't._
2. Any new features are code complete and not missing any functionality required for release.
   > _Once in `dev`, the feature is considered part of the next release and can be pushed out at any time. Any broken features will be reverted._
3. All new or updated functionality must be documented in the [changelog](../tree/dev/docs-mslearn/toolkit/changelog.md).
   > _See [Changelog guidance](#-changelog-guidance) for details about changelog requirements._
4. All new or updated functionality must be documented in the [documentation](../tree/dev/docs).
5. Update the [list of available tools](https://aka.ms/finops/toolkit#available-tools) on the documentation home page.

Once the above requirements have been met, the feature branch can be merged into `dev` using the following steps:

1. From a command prompt, run `cd <root>/src/scripts; ./Merge-DevBranch features/<name>` to sync the branch with `dev`.
2. Commit the changes and push to the feature branch.
3. Create a PR to merge the feature branch into `dev`.
4. Follow the normal PR process to merge the PR.

<br>

## 🤖 Automated release PR

The [Release PR workflow](../actions/workflows/release-pr.yml) automates every release step that needs no human and no external repo, then opens a draft PR from a `bot/release-v<N>` branch into `main`. The PR merges with a merge commit after code owner approval. The [Release auto-merge workflow](../actions/workflows/release-automerge.yml) merges it automatically when a human adds the `Status: 🤖 Autopilot` label. The Release PR workflow never merges, rebases, resets, or force-pushes, and it never pushes to `dev` or `main`.

**What it does**

1. Checks the release is not already tagged and that `dev` and `main` share history.
2. Creates `bot/release-v<N>` from `dev` and merges `main` into it. If `main` conflicts, it keeps the `dev` side and lists the files in the PR.
3. Runs [Start-Release](../tree/dev/src/scripts/Start-Release.ps1): release tracking issue, next milestones, version bump (strips the prerelease label), changelog section, Bicep CLI.
4. Builds the toolkit and runs unit, lint, and toolkit integration tests. Then it builds the Power BI templates and runs `Package-Toolkit -CopyFiles`.
5. Pushes the branch and opens the PR with the manual steps as a checklist. Packaged files are in the `release-files` artifact on the run.

**How to run it**

1. Finish the work in `dev`. Run **Actions > Release PR > Run workflow** from `dev` with **Dry run** on to rehearse. The same dry run also runs monthly on the 15th.
2. Run it again with **Dry run** off to push the branch and open the PR.
3. Complete the manual checklist in the PR body (Power BI packaging, Docs, Bicep Registry, and AQT PRs, GitHub release, announcements).
4. If `dev` changes, re-run the workflow. It merges `dev` into the existing branch and updates the PR. Boxes you ticked stay ticked. Conflicts on only the `ms.date` line are set to today automatically. For any other conflict, merge `origin/dev` into the branch by hand, push, and re-run.
5. Mark the PR ready for review. A code owner approves it.
6. Add the `Status: 🤖 Autopilot` label. The Release auto-merge workflow turns on auto-merge with a merge commit, and GitHub merges when the required checks pass. Never squash or rebase.
   - To stop the merge, add `Status: ⛔ Blocked` or remove `Status: 🤖 Autopilot`. The workflow turns auto-merge off, and the **No Blocked label** check fails while the Blocked label is on the PR.
   - The workflow never adds the Autopilot label. A human does.

**Requirements** (repo or org admins configure these)

- Repo settings **Allow merge commits** and **Allow auto-merge** are on.
- A ruleset on `main` that allows only the merge commit method, requires code owner review, and requires the `CI` and `No Blocked label` status checks. Without merge commits the PR can only be squashed, which breaks history.
- A way to open the PR: the `RELEASE_APP_ID` variable and `RELEASE_APP_PRIVATE_KEY` secret for a GitHub App (contents, pull requests, and issues write; add workflows write only if a push is rejected because `dev` changed a workflow file). A real run requires it and fails in the first step without it, before anything is created. `GITHUB_TOKEN` is not enough: it cannot open PRs in this org, and PRs it opens do not start CI, so required checks never report. Dry runs do not need the app.
- The `pulls-00-main-branch` policy normally comments and labels PRs into `main` as blocked. It exempts titles like `chore: Release v16 to main`. Confirm that after the first run.

To test locally, run `src/scripts/New-ReleasePr.ps1 -DryRun`.

<br>

## 🚀 Publishing an official release

1. Review the [changelog](../tree/dev/docs-mslearn/toolkit/changelog.md) to ensure it encapsulates all changes.
   - Move all released changes to an official numbered version section.
   - If there are committed changes in a feature branch that you want to mention, add them to an "Unreleased" section.
2. Update the version.

   ```powershell
   <root>/src/scripts/Update-Version [-Major|Minor|Patch]
   ```

3. Build all toolkit templates and resolve any issues.

   > _This step is optional, but can catch issues earlier. You can also add the `-Build` parameter to the publish command in the next step._

   ```powershell
   <root>/src/scripts/Build-Toolkit
   ```

4. Publish each template to the target repo.

   > _Bicep modules are published to the Bicep Registry, PowerShell in the PowerShell Gallery, and everything else in the Azure Quickstart Templates. Note that PowerShell is published separately and not included here. The optimization workbook is also published to the Application Insights Workbooks repo, which holds the copy that Azure Advisor shows in the Azure portal._

   1. Update your fork and local clone of the target repo (for example, Bicep Registry or Azure Quickstart Templates).
      > _Make sure you're in the main/master branch of the target repo when publishing a new template. If in another folder, the script will assume you're updating that branch and not create a new one._
   2. Copy template files to the target repo and start a PR:

      ```powershell
      cd <root>/src/scripts
      ./Publish-Toolkit "finops-hub|governance-workbook|optimization-workbook" -Commit
      ```

      > _Azure Quickstart Templates rejects a changed template unless `metadata.json` names a successful deployment of it. Deploy `<root>/release/<template>/azuredeploy.json` to a test resource group first, then add `-DeploymentName <deployment> -CorrelationId <id>` to the command. Get the correlation ID with `az deployment group show --resource-group <rg> --name <deployment> --query properties.correlationId --output tsv`._

      For the Azure Advisor copy of the optimization workbook, check the [history of the Cost Optimization folder](https://github.com/microsoft/Application-Insights-Workbooks/commits/master/Workbooks/Azure%20Advisor/Cost%20Optimization) for changes made only in that repo and port them to `<root>/src/workbooks/optimization` first, because publishing overwrites them. Then run:

      ```powershell
      cd <root>/src/scripts
      ./Publish-Toolkit "advisor-workbook" -Commit
      ```

      > _The command only replaces workbooks that the repo already has. If it reports a skipped file, add that file by hand only if it's a new workbook._

   3. Open the PR URL from the console and complete the PR template requirements.
      > _If a name hasn't been set, use `New FinOps toolkit template – <template-name>`._
   4. Review the code that's changed in the PR, verify that the changelog covers everything, and update as needed.
   5. If you need to change anything, re-run the publish command without committing:

      ```powershell
      cd <root>/src/scripts
      ./Publish-Toolkit "finops-hub|governance-workbook|optimization-workbook" -Build
      ```

      > _For Azure Quickstart Templates, add `-DeploymentName <deployment> -CorrelationId <id>` again. If the template changed, deploy it again first and use the new deployment. Otherwise, `metadata.json` keeps the old test deployment and the repo rejects the PR._

   6. Switch to the target repo folder and verify your changes were applied correctly.
   7. Commit and push your changes.
   8. Return to the PR URL and publish the PR.
   9. Check back after 1 hour to see if there any failed checks.
      1. If there are errors, click the Details link to understand what needs to be fixed.
      2. Fix any issues in the FinOps toolkit codebase (not in the target repo).
      3. Repeat steps 5-9 until all issues have been resolved.
   10. Check back after 2-3 days to see if your PR is completed.
       > _Bicep Registry and Azure Quickstart Template repos are manually reviewed and closed 2-3x per week. If you don't see an update, contact the ARM team._

5. Finalize the release.

   1. Update the [milestone](../milestones).

      1. Review all issues in the milestone, move anything that needs to be pushed, and close any completed items.
      2. Close the milestone when all issues have been closed or moved.

   2. Ensure all tests pass:

      ```powershell
      <root>/src/scripts/Test-PowerShell
      ```

   3. Package all release files, except Power BI, which is packaged after the merge to main:

      ```powershell
      cd <root>/src/scripts
      ./Package-Toolkit -Build -CopyFiles
      ```

   4. Check the docs for broken links:
      1. Create a personal fork of the main repo.
      2. If you already have one, update it to the latest.
      3. Enable GitHub pages in your fork to use the `dev` branch `docs` folder.
      4. Verify the `pages build and deployment` action completes successfully.
      5. Open a dead link checker (for example, [deadlinkchecker.com](https://www.deadlinkchecker.com/website-dead-link-checker.asp)) and check `https://{your-username}.github.io/finops-toolkit`.
         - Ignore **link/href** errors for new pages that have not been released in the official `main` branch.
         - Ignore any **Download** errors for the new release or any new files that haven't been released in the official `main` branch.
         - Ignore the **Full changelog** error for the new release, which hasn't been released in the official `main` branch.
         - Ignore the 403 error for learn.finops.org.
         - Ignore any 429 errors from GitHub. These are caused due to all the contributor links that are checked.
      6. Fix any broken links, push changes, and rerun the tool.

   5. Merge to main: run the [Release PR workflow](#-automated-release-pr). After code owner approval, add the `Status: 🤖 Autopilot` label to the PR it opens. It auto-merges with a merge commit.

      > _`Merge-DevBranch main` pushes directly to `dev` and `main`, which branch rules block. Use it only for feature branches._

   6. Verify [documentation](https://aka.ms/finops/toolkit) updated correctly.

      > _The documentation site may take 5 minutes to update after the merge is committed. If not updated, look at [GitHub actions](../actions/workflows/pages/pages-build-deployment) to see if there are any failures._

   7. Make sure the demo hub is on this release and has current data, because the demo reports are saved with its data. This deploys or updates the hub, loads history for a new hub, and waits until data is ingested. See [Deploy-Demo](../tree/dev/src/scripts/README.md#-deploy-demo).

      ```powershell
      cd <root>/src/scripts
      ./Deploy-Demo
      ```

   8. Package the Power BI files on Windows with Power BI Desktop installed:

      ```powershell
      cd <root>/src/scripts
      ./Package-PowerBI -Unattended
      ```

      > _Builds the templates, saves each demo report as a PBIX file with Power BI Desktop, validates the files, and packages them. Takes about an hour. Don't use the mouse or keyboard while it runs. If it stops because the reports were built from a test open data URL, rerun once with `-Build`._
      >
      > _First, sign in to Power BI Desktop and refresh one demo project from `<root>/release/pbix` by hand. That stores the data source credentials and makes the **Public** sensitivity label available. The command can't sign in or answer a credential prompt: a sign-in window makes it print ACTION NEEDED and wait for you, and missing credentials fail the refresh._
      >
      > ⚠️ _If the sensitivity label isn't **Public**, the report will not open for anyone outside of Microsoft. Validation fails when a demo report has any other label._

      If a report can't be saved automatically, the command names the step that failed and saves a screenshot next to the PBIX file. Save that report by hand, then rerun the command:

      1. Run `./Package-PowerBI -Open` to open the projects that still need to be saved.
      2. Refresh the report so demo data is loaded.
      3. Select **File** > **Save as**, keep the `<root>/release/pbix` folder, and change the file type to PBIX.
      4. Change the sensitivity to **Public**. If the option is disabled, close the file and reopen it.
         > _Queries are already trimmed and the **Get started** page is already selected. There is nothing else to change._

      Confirm all 3 files were created: PowerBI-kql.zip, PowerBI-storage.zip, and PowerBI-demo.zip.
   9. Tag and publish a [new release](../releases/new):
      - After publishing, run `Package-Toolkit -UploadArchives` to upload pinned archives (for example, the SRE agent recipe). See [Release archives](Release-archives).
      1. Create a tag on publish using the "vX.X" format.
      2. Set the **Target** to `main`.
      3. Set the **Previous tag** to the previous release tag.
      4. Set the name to `Toolkit vX.X`.
      5. Copy the body from the previous release to use as a template.
      6. Change the "New in" header to use the new version number.
      7. Summarize changes from the changelog in the **New in** and **Updated** sections.
         - Simplify to only include one line per tool.
         - Each tool should be linked to its doc page.
         - Don't link features to their respective pages (for example, PowerShell commands).
         - Don't list every small change. Use "various bug fixes and improvements" to keep it simple.
      8. If the Azure Quickstart Templates repo is not updated, add a note. Otherwise, comment the note out for use in the next release.
         > 💡 _Don't forget to comment this out after the AQT repo is updated!_
      9. Update the list of direct and indirect contributors.
         - Use the "Generate release notes" feature to get a list of all code contributors.
         - Carefully review the list to ensure everyone is covered since feature branch PRs get merged, which can hide contributors.
         - If they made a code change, add them to the contributor list.
         - If they filed an issue, reviewed a PR, or participated in on- or offline discussions, add them to the list of supporters.
      10. Update the discussion and changelog links in the footer. Keep the blog and download links commented out. After the announcement is published on the FinOps blog, set the blog link to the URL of the post and uncomment it. The download link stays commented out because it only points at the release page.
      11. Upload all files from the release folder:
          - ZIP files for templates like hubs and workbooks.
          - Power BI PBIX and PBIT files.
          - Open data CSV and JSON files.
          - ZIP file for sample data files.
          - **DO NOT** copy Bicep, PowerShell, PBIP, or image files.
   10. Update the related discussion.
   11. Update all issues to `Status: Released`.
   12. Update the `Toolkit / Should return all known releases` PowerShell integration test based on the latest version.

       > _See `src/powershell/Tests/Integration/Toolkit.Tests.ps1` > `Get-FinOpsToolkitVersion` > `Should return all known releases`_

       1. Add the latest public version to the `$expected` variable.
       2. Update the file checks to include/exclude any new/removed files.

<br>

## 📜 Changelog guidance

Our changelog is written for our customers, not developers. It should be easy to read and understand and should not include any technical details. It should be written in a way that a customer can read it and understand what's new in the release without requiring any additional context or internal details about how solutions were designed or built.

We follow a simplified version of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Specifically:

- Every major, customer-impacting change should be called out in the changelog.
- Unreleased features are in an "Unreleased" section, which is at the top of the changelog.
  - This is typically only available in `dev` and is generally not released to the public documentation.
  - Before we release, we rename "Unreleased" to the desired version number.
- Each version should be in its own section, formatted as `vX.X` (for example, `v0.1`) and prepended with an emoji to indicate the type of release:
  - 🚀 for major releases (for example, 2.0).
  - 🚚 for minor releases (for example, 1.1).
  - 🛠️ for patch releases (for example, 1.0.1).
  - 🪛 for update releases (for example, 1.0.0-preview.2).
- Group changes by tool and type of change.
  - Each tool has its own section with its corresponding emoji and bolded text (for example, `🏦 **FinOps hubs**`).
  - Types of changes are in a numbered list with their emoji and text in the following order:
    - `➕ Added` for new features.
    - `✏️ Changed` for changes in existing functionality.
    - `✖️ Deprecated` for soon-to-be removed features.
    - `🗑️ Removed` for now removed features.
    - `🛠️ Fixed` for any bug fixes.
    - `🔒 Security` in case of vulnerabilities.
  - Under each type of change, add a numbered list of all changes of that type to that tool.
    - Keep updates short and to the point. Limit to one line.
    - Link to the documentation, when applicable.
    - Link to issues, when available.
- Below the all tool changes, add a link to the release downloads.

<br>
