# Is total screen/audio capture actually useful?

Research date: 2026-10-27. Bottom line: **the evidence does not show that "record everything and search it later" improves everyday recall or productivity for healthy knowledge workers.** It supports narrower claims. Unified search over items you have already seen, such as mail, files and web pages, makes re-finding easier, and people search it mostly by date and person. Personal image streams work as memory cues, with the strongest results in memory-impaired patients. AI meeting recaps speed up catch-up but lose some detail. I found **no peer-reviewed or independent measured evaluation** of Microsoft Recall, Rewind/Limitless or Screenpipe; their usefulness claims are vendor claims. For a privacy-minded user who already has shell history, browser history, mail search and file search, the marginal benefit of a total-capture tool is unproven. Its costs are documented.

Evidence labels: **[PR]** peer-reviewed; **[TR]** technical report or government evaluation without peer review; **[PP]** preprint; **[V]** vendor/company statement; **[2°]** secondary source.

## Lifelogging and total capture (2006–2016)

- **MyLifeBits had no user evaluation.** The CACM paper describes the architecture and one person's (Gordon Bell's) archive built over about five years. It argues "the easiest and safest thing is simply to keep it all", but it measures no retrieval or memory benefit. [PR, design/experience report, n=1] [Gemmell, Bell & Lueder 2006](https://dl.acm.org/doi/10.1145/1107458.1107460), [author copy](https://www.dourish.com/classes/readings/Gemmell-MyLifeBits.pdf)
- **The main critique** (Sellen & Whittaker, CACM 2010) finds that evaluations "have yet to provide overwhelming evidence of effectiveness" and that "extended usage studies show little impact outside research labs". Few total-capture systems were in use even inside the labs that built them. Other points:
  - Lecture recordings did not significantly improve grades.
  - Meeting-capture systems saw "little uptake of sophisticated records".
  - Digital family archives were rarely accessed, and digital items were under 2% of the objects people chose as mnemonically significant.
  - Desktop search "is used only infrequently".
  - Most everyday memory failures are prospective (forgetting to do things), but lifelogs target retrospective memory.

  The authors propose designing for five goals instead of total capture: recollecting, reminiscing, retrieving, reflecting and remembering intentions. [PR, review/position] [Sellen & Whittaker 2010](https://dl.acm.org/doi/10.1145/1735223.1735243), [MSR PDF](https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/p70-sellen.pdf)
- **People skip the record when they think they remember.** Kalnikaité & Whittaker (CHI 2007), as summarized in the critique above: even when a digital record was accurate and complete, users did not consult it if they felt they could remember unaided. Users also traded accuracy for speed of access. [PR; findings taken from the CACM summary, original not read] [Kalnikaité & Whittaker 2007](https://doi.org/10.1145/1240624.1240635)
- **SenseCam in healthy users: images help, and the help fades.** In a lab study, 19 people were recruited, 15 were analysed and 10 were retested at 4 months. Own images improved recall of events relative to control days.
  - The images' power to trigger true recollection ("remember") appeared to decline along with ordinary forgetting.
  - The ability to infer what happened ("know") stayed stable from 3 days to 4 months.
  - Passively captured images were as good as deliberately taken ones.

  The commonly repeated "benefit fell off after three months" comes from the CACM summary; the paper itself tested at 3 days, 10 days and 4 months. [PR, small lab experiment] [Sellen et al. 2007](https://dl.acm.org/doi/10.1145/1240624.1240636), [PDF](https://vislearn-web-html-6d947f.bwpages.de/HTML/publications/papers/2007/CHI07_SensecamMemory.pdf)
- **Lifelogs mainly support inference, not re-experiencing.** Visual lifelogs prompted detailed, recollection-like memories, while location data supported reconstructing habits. [PR] [Kalnikaite et al. CHI 2010](https://www.microsoft.com/en-us/research/publication/now-let-me-see-where-i-was-understanding-how-lifelogs-mediate-memory/)
- **Clinical results are the strongest, but they come from single cases.**
  - Berry et al. (2007) studied one patient with limbic encephalitis, who normally could not recall events after 3–5 days. After reviewing SenseCam images every ~2 days for 2 weeks, she recalled about 80% of recent events, better than with a written diary. [PR, n=1] [Berry et al. 2007](https://doi.org/10.1080/09602010601029780), details via [Semantic Scholar](https://www.semanticscholar.org/paper/The-use-of-a-wearable-camera,-SenseCam,-as-a-diary-Berry-Kapur/9b6410edb7ffde13f8bb65c6bbde985be4ffc7ad)
  - Silva et al. (2013) studied 15 younger and 14 older healthy adults within subjects. Neuropsychological scores, especially memory and executive function, were higher immediately after SenseCam review than after diary re-reading. This is a short-term "cognitive stimulant" effect, not proof of everyday benefit. [PR] [Silva et al. 2013](https://pubmed.ncbi.nlm.nih.gov/23415129/)
- **Later survey:** the field's open questions were the same in 2016: what to capture, retrieval cues, long-term benefit, and ethics. [PR, survey] [Harvey, Langheinrich & Ward 2016](https://repository.essex.ac.uk/15737/)

## Re-finding and personal information management

- **Re-finding is common.**
  - Up to 40% of web queries were re-finding queries in a one-year Yahoo log of 114 users plus a survey of 119 people; 40% is the authors' upper bound. [PR] [Teevan et al. 2007](https://dl.acm.org/doi/10.1145/1277741.1277770)
  - Page revisitation was 45.6% in a 2004–05 click-stream study of 25 users over 52–195 days, down from 58–81% in 1990s studies. The rate "strongly depends on interpretation" (nearly 70% if dynamic pages are counted). [PR] [Obendorf et al. 2007](https://www.eelcoherder.com/images/publications/web_page_revisitation_revisited.pdf)
- **Unified "seen-it" search helps, mainly for mail and files** (Stuff I've Seen, SIGIR 2003). 234 Microsoft employees used it for 6 weeks.
  - Usage: 4.4 queries/day, on 84% of workdays. 76% of items opened were email.
  - Item age: 6.6% of opened items were first seen that day, 21.9% within a week, 45.9% within a month and 89.4% within a year.
  - Cues: users sorted by **date** far more than by relevance rank, and 25% of queries contained a **person's name**.
  - Questionnaire (n≈45): ease of finding rose for files and email. The gain for web pages was small, "since good web search tools exist". [PR, field deployment + logs] [Dumais et al. 2003](https://sigir.org/files/forum/2015D/p028.pdf)
- **People prefer navigation, and better search did not change that.** Users estimated they used folder navigation for 56–68% of file retrievals and search for only 4–15%, with Google Desktop/Spotlight versus older tools. Better search engines did not consistently increase search use. These figures are self-reported. [PR] [Bergman et al. 2008](https://dl.acm.org/doi/10.1145/1402256.1402259)
- **What makes re-finding hard:** in a study of 21 people re-finding email, difficulty was tied to how long ago the message was read and whether they remembered when it was sent and who received it. Time and people again. [PR] [Elsweiler, Baillie & Ruthven 2011](https://doi.org/10.1007/978-3-642-20161-5_57)
- **Implication:** the retrieval cues that matter (when, who, which app) are already present in mail, browser history, shell history and file mtimes. No study I found compares full screen-capture search against a well-configured set of existing history and search tools.

## AI-era evidence (2023–2026)

- **Recall, Rewind/Limitless, Screenpipe: no independent evaluation found.** Searches for user studies, field deployments or measured evaluations returned only vendor pages and "alternatives" listicles. Treat claimed time savings as marketing.
- **Closest academic analogue:** Memoro (CHI 2024) is an LLM-based wearable *audio* memory assistant. In a lab study with 20 participants, it reduced the time spent interacting with the device and increased confidence in recalled information, without hurting conversation quality. The baseline was also rated helpful. [PR, lab study] [Zulfikar, Chan & Maes 2024](https://dl.acm.org/doi/10.1145/3613904.3642450)
- **Meeting recap (vendor-run).** 57 Microsoft employees were assigned by whether their division had Copilot access, not randomly; 33 had it. They wrote a summary of a "missed" 35-minute meeting.
  - Copilot users were much faster (the largest speed gain in the report) and found the task 58% less draining.
  - Their summaries captured **11.06 of 15** key details versus **12.40 of 15** without Copilot.
  - The authors say real-world speedups are "likely to be much lower". [TR, not peer reviewed, vendor] [Cambon et al. 2023](https://www.microsoft.com/en-us/research/wp-content/uploads/2023/12/AI-and-Productivity-Report-First-Edition.pdf)
- **UK government Copilot pilot (DBT).** 1,000 licences ran for 3 months; the evaluation used a diary study with a 32% response rate and had no overall counterfactual.
  - "Transcribing or summarising a meeting" was the most-reported use case (16.4% of 1,424 diary entries).
  - It saved about 0.7 h per task after adjusting for unused outputs and novel tasks.
  - The evaluation "did not find evidence that time savings have led to improved productivity".
  - 22% of respondents identified hallucinations and 11% were unsure.
  - Benefits clustered in neurodiverse users, non-native English speakers and a hearing-impaired user. [TR, government] [DBT 2025](https://assets.publishing.service.gov.uk/media/68adbe409e1cebdd2c96a19d/dbt-microsoft-365-copilot-evaluation.pdf)
- **Transcripts invent content.** About 1% of Whisper transcriptions (2023 API, 13,140 segments) contained entire hallucinated phrases or sentences, and 38% of those included explicit harms. Hallucinations were more likely with longer pauses, as in aphasic speech. Screenpipe and similar tools build their audio index on Whisper-family models, so search results and summaries can cite things that were never said. [PR] [Koenecke et al. FAccT 2024](https://dl.acm.org/doi/10.1145/3630106.3658996), [arXiv](https://arxiv.org/abs/2402.08021)
- **Cognitive offloading is real for saved items, but weaker than popularly claimed.**
  - Taking photos impairs memory for the photographed objects ([Henkel 2014](https://journals.sagepub.com/doi/abs/10.1177/0956797613504438), [PR]).
  - Screenshotting impairs memory even more than photographing, across 3 experiments ([Lurie, Fabrizio & Westerman 2025](https://doi.org/10.3758/s13421-025-01711-2), [PR]).
  - Saving a file can improve memory for what you learn *next* ([Storm & Stone 2015](https://doi.org/10.1177/0956797614559285), [PR]).
  - The headline "Google effect" Stroop result of Sparrow et al. 2011 **failed a preregistered, well-powered replication** ([Camerer et al. 2018](https://doi.org/10.1038/s41562-018-0399-z), [PR]; [Sparrow et al. 2011](https://doi.org/10.1126/science.1207745)). Do not cite "Google makes us forget" as settled.

## Where it helps, where it does not, and the costs

- **Helps (moderate evidence):**
  - Re-finding recently seen personal items with time and person cues (SIS).
  - Memory rehabilitation through structured image review in amnesia and possibly early dementia (single cases and small samples).
  - Catching up on missed meetings, and accessibility: hearing impairment, neurodivergence, non-native speakers (pilot and vendor studies).
- **Not shown:**
  - Long-term recall gains for healthy users.
  - Organisation-level productivity.
  - Benefits that persist once novelty wears off.
  - Superiority over existing history and search tools.
  - Help with prospective memory, the dominant everyday failure.
- **Costs reported in studies:**
  - **Bystanders:** in a one-week wearable-camera study of 36 people, lifeloggers worried about bystanders' privacy and withheld images, although they reported almost no objections from bystanders. [PR] [Hoyle et al. 2014](https://dl.acm.org/doi/10.1145/2632048.2632079)
  - **Review burden:** some participants preferred physically controlling capture in the moment so they could avoid "burdensome review" afterwards (same study).
  - **Fidelity:** less complete summaries, and hallucinations in transcripts and assistant output (see above).
  - **Disuse:** archives are rarely revisited (Sellen & Whittaker).
- **Storage and CPU/battery:** I found no peer-reviewed measurements, only vendor figures (not used here).

## Market signal (weaker evidence)

- **Recall:** announced May 2024 as on by default. On 2024-06-07 Microsoft made it opt-in with Windows Hello and encryption. It was then pulled from the general Copilot+ launch to a Windows Insider preview, and the preview slipped from October to December 2024. [V] [Windows blog, with dated updates](https://blogs.windows.com/windowsexperience/2024/06/07/update-on-the-recall-preview-feature-for-copilot-pcs/) It reached general availability on Copilot+ PCs on 2025-04-25, still labelled "preview", with the EEA later in 2025. [V] [Windows blog](https://blogs.windows.com/windowsexperience/2025/04/25/copilot-pcs-are-the-most-performant-windows-pcs-ever-built-now-with-more-ai-features-that-empower-you-every-day/) This signals privacy pushback; it says nothing about usefulness.
- **Rewind → Limitless → Meta:** Rewind, a Mac app that captured screen and audio, rebranded as Limitless and pivoted to a pendant. Meta acquired Limitless on 2025-12-05. The CEO's post said non-Pendant functionality "like Rewind" would be sunset and Pendant sales stopped. [2° quoting company post] [CNBC](https://www.cnbc.com/2025/12/05/meta-limitless-ai-wearable.html) Shutting down the flagship screen-capture product is consistent with weak demand for desktop total capture, but that is an inference.

## What this means for choosing a tool

- If the real pain is "where did I see X", first improve existing indexes: browser history search, mail search, shell history (for example atuin) and a file indexer. The research favours **time and person cues over full-text recall**, and those cues already exist there.
- A total-capture tool is most defensible for a narrow, time-boxed use: meeting audio you are allowed to record, or a specific memory or accessibility need. Use it with retention limits, and treat transcripts and AI answers as leads to verify, not records.
- If you trial one, measure it yourself: log each time you actually query it and whether it found something the existing tools could not. The Sellen/Whittaker, Bergman and SIS results all predict low query rates after the novelty period.

## Unverified / gaps

- No independent study of Recall, Rewind/Limitless, Screenpipe or OpenRecall usage frequency, retrieval success or OCR accuracy was found. Absence of evidence, not evidence of absence.
- The Kalnikaité & Whittaker (2007) and Petrelli & Whittaker (<2% digital mementos) findings are taken from the Sellen & Whittaker summary; the original papers were not read.
- The long-term retention reported for the Berry et al. patient ("many months later") comes from secondary summaries; the exact interval was not confirmed.
- The [Allé et al. 2017 systematic review](https://doi.org/10.1007/s11065-016-9337-x) of wearable cameras and autobiographical memory was not read (paywalled); its scope and conclusions are unverified here.
- I found no peer-reviewed evaluation of LLM *meeting-summary* factual error rates in real use; the evidence above is Copilot rubric completeness, self-reported hallucinations and ASR hallucination rates.
- The Limitless acquisition terms come from news coverage quoting the company post; the original post URL could not be retrieved.
- I found no resource-cost (storage/CPU) measurements outside vendor documentation.
