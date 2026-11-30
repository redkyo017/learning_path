# Roadmap + official-MCP prompts

For learning paths built from a roadmap.sh roadmap with an official knowledge MCP server as the source of facts. They pair with
the sub-skill `skill_roadmap_mcp.md`. For other subjects use `basic_prompt.md` + `skill.md`.

<!-- ===== v1 - the original request (2026-11-29), kept as written =====
Produced aws_devops_sre/operator. Answers given in the question round follow it. -->

I want to master devops roadmap as fast as humanly possible — fast, but real: by the end I must be able to master the needing AWS skill for my job.

About me: see LEARNER_PROFILE.md, plus for this subject: [current level, anything not in the profile]. Time: 3 hours/day for about 7 days — or recommend a number. Practice environment: [local Docker / my AWS account / pen & paper / ...]. Source of truth: I have this devops roadmap from roadmap.sh: "/Users/hunghd/Downloads/devops.pdf" use it as the sylabus (tell me if you can not parse the content correctly), I also installed the AWS knowledge MCP server, use it effectively.

Skip the traditional learning path wherever it doesn't pay off — but keep the load-bearing fundamentals, and tell me which ones they are and why. Give me:
1. The unconventional strategy expert practitioners actually use to get good at this fast: the ~20% of concepts and skills that carry most real-world use, and the order to learn them in (what depends on what).
2. The exact mistakes that waste most beginners' time — for each, how I'd notice I'm making it and what to do instead.
3. An aggressive 7-day practice plan that fast-tracks real results: every day ends with something I did (lab, solved problems, built artifact), not just something I read, plus a self-check that proves the day is done and a short spaced review of earlier days.
4. Checkpoints (e.g. end of each week) that test me without notes, and a final capstone that matches my outcome above.

Rules for you:
- Accurate over impressive. For anything that changes (tool versions, exams, APIs, prices, best practices), check current official sources, state the version/date you target, and link the sources. If unsure, say so instead of guessing.
- "Top 1%" and "80%" are figures of speech — don't invent statistics. Back advice with evidence (learning research, official docs, experienced practitioners) or label it as your judgment.
- If my time budget doesn't fit my goal, push back and propose an honest number or a narrower scope.
- Tell me where to use AI as tutor/checker (quizzing me, reviewing my solutions, explaining errors) and where I must work without it so the skill sticks.
- Use the local skill.md file as the standard skill.

Ask me questions before answering it: one round, at most 7, only questions whose answers would change the plan — each with a suggested default I can accept by replying "defaults". Then proceed.

Answers in the question round: job = team resources (ALB, ECS, scaling policy, ACM, WAF, CloudFront, network between the
team account and another, both directions); self-taught intermediate, never systematic; extend the existing path;
Bitbucket + CodePipeline only lightly (a dedicated team owns pipelines); personal account, ap-southeast-1; rest delegated.


<!-- ===== v2 template (2026-11-30) - same intent, slotted =====
What changed vs v1, and why:
- Size and budget are slots with a stop rule: v1 had none, and up to half the output tokens came after the first drafts.
- The roadmap is triaged against existing paths first, so overlap is linked instead of rewritten.
- Facts are collected once from the MCP into a frozen sheet; writers may not add facts.
- I try a first small runnable slice, sized for the path, before the rest is written.
- Fix rounds are capped by severity; minor findings go to ENHANCEMENTS.md.
Fill the [BRACKETS]; delete optional lines you don't need. -->

I want to master [ROADMAP, e.g. "the roadmap.sh DevOps roadmap"] as fast as humanly possible - fast, but real: by the end I must be able to [CONCRETE OUTCOME AT WORK].

Syllabus: [PDF path / roadmap.sh URL] (tell me if you can't parse it correctly). Official knowledge MCP: [aws-knowledge / google-developer-knowledge / confluent / none - use official docs]. Use it for guidelines, use cases and practice, not only for facts.

About me: see LEARNER_PROFILE.md, plus: [level in this subject, what my team owns, what other teams own]. Time: [hours/day] for [N days - or recommend]. Environment: [my account + region / local Docker], spending limit [amount]. Existing paths to extend, not repeat: [path or "check the repo"].

Size: [lite / standard / deep - default standard]. Budget: [time, agents or tokens - or propose one]. Stop and ask me at 1.5x.

Skip the traditional path wherever it doesn't pay off, but keep the load-bearing fundamentals and tell me why. Give me:
1. A roadmap map: each topic as core / lite / already in this repo / skipped, with reasons, ranked by my outcome. I approve it before anything is written.
2. The strategy, the few concepts that carry most real use in dependency order, and beginner mistakes (how I'd notice, what to do instead).
3. Daily practice on one growing [stack], each day ending in something done, a self-check and spaced review.
4. No-notes checkpoint(s) and a capstone that matches my outcome.

Rules for you:
- Use the local skill_roadmap_mcp.md file as the standard skill, and read LESSONS.md first.
- Accurate over impressive: facts come from the MCP or official docs with link and date; unresolved = "check".
- "Top 1%" / "80%" are figures of speech: don't invent statistics.
- If my time doesn't fit the outcome, push back. Extra days need my OK.
- Build the first day (and any pre-flight) as a pilot first. I try the first small runnable slice (you propose it: cloud days, local labs or one day's exercises) before you write the rest: [yes / no].
- Anything you changed, skipped or couldn't run, say it plainly.

Ask me one round of at most 5 questions, each with a default I can accept by replying "defaults". Then proceed.
