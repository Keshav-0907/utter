import { Reveal } from "@/components/Reveal";
import { ScrubText } from "@/components/ScrubText";
import { Steps } from "@/components/Steps";
import { downloadUrl, githubUrl, latestVersion } from "@/lib/release";

/** All figures were measured on a MacBook with an M4 chip and 16 GB of memory. */
const transcription = [
  { label: "Saying the sentence", seconds: 8.2, note: "how long the speech itself lasts" },
  { label: "Apple Speech", seconds: 0.28, note: "built into macOS" },
  { label: "Parakeet", seconds: 0.11, note: "the default, a 450 MB download" },
];

/** For one sentence that needs cleanup; sentences that do not are typed straight away. */
const cleanupTime = [
  { label: "Qwen3 1.7B", seconds: 0.7, note: "the default on a 16 GB Mac" },
  { label: "Qwen3 4B", seconds: 2.3, note: "a little more accurate" },
];

const pace = [
  { label: "Typing", words: 40, note: "a commonly cited average" },
  { label: "Dictating with Utter", words: 129, note: "one person's running average in the app" },
];

/** The 28 test sentences, one mark each: right, left exactly as said, or changed wrongly. */
const accuracy = [
  { label: "Qwen3 1.7B", right: 22, untouched: 5, wrong: 1 },
  { label: "Qwen3 4B", right: 26, untouched: 1, wrong: 1 },
];

const compare: [string, string, string, string][] = [
  ["Where your voice is processed", "On the company's servers", "On your Mac", "On your Mac"],
  ["Works with no internet", "No", "Yes", "Yes"],
  ["Fixes a mid-sentence correction", "Yes, on their servers", "No. It types every word, slips included", "Yes, on your Mac"],
  ["Choose the model", "No", "No", "Yes, or add one from Hugging Face"],
  ["Price", "Usually a monthly subscription", "Free", "Free"],
  ["Code you can read", "Rarely", "No", "Yes"],
];

/** The speech models, as the app's Models page lists them. Measured on an M4 with 16 GB. */
const speechModels = [
  ["Apple Speech", "Built in", "None", "Part of macOS 26 and later. Words appear as you speak and it adds nothing to Utter's memory."],
  ["Parakeet", "450 MB", "0.7 GB", "The default. English, very fast and very accurate: 16 seconds of speech in about 0.15 s."],
  ["Qwen3-ASR 1.7B", "2.4 GB", "1.9 GB", "The most accurate. It transcribes while you speak, so even a long dictation is done about a second after you stop."],
];

/** A model card the way the app draws it, for the Models panel. */
const card = [
  ["Download", "450 MB"],
  ["Memory", "0.7 GB"],
  ["Speed", "Very fast"],
  ["Accuracy", "Very good"],
];

/** `accentLast` paints the final bar blue, for charts where the last row is the point being made. */
function Bars({
  rows,
  max,
  unit,
  accentLast = false,
}: {
  rows: { label: string; value: number; note: string }[];
  max: number;
  unit: string;
  accentLast?: boolean;
}) {
  return (
    <ul className={accentLast ? "bars-chart accent-last" : "bars-chart"}>
      {rows.map((row) => (
        <li key={row.label}>
          <span className="bar-label">{row.label}</span>
          <span className="bar-track">
            <span className="bar-fill" style={{ width: `${Math.max(0.6, (row.value / max) * 100)}%` }} />
          </span>
          <span className="bar-value">
            {row.value} {unit}
          </span>
          <span className="bar-note">{row.note}</span>
        </li>
      ))}
    </ul>
  );
}

export default async function Home() {
  const version = await latestVersion();

  return (
    <main>
      {/* The headline and the film share the first screen: the film starts above the fold. */}
      <section className="wrap hero">
        <Reveal className="hero-top" step={90}>
          <h1>
            Dictation that types what you{" "}
            <span className="swap">
              <span className="swap-old" aria-hidden="true">
                said
              </span>
              <span className="swap-new">meant.</span>
            </span>
          </h1>
          <div className="hero-side">
            <p className="lede">
              Hold a key, speak, and Utter types it wherever your cursor is. Change your mind halfway through a
              sentence and it keeps the version you wanted.
            </p>
            <div className="actions">
              <a className="cap-button solid" href={downloadUrl}>
                Download .dmg <span className="version">({version})</span>
              </a>
              <a className="cap-button" href={githubUrl} target="_blank" rel="noreferrer">
                GitHub
              </a>
            </div>
          </div>
        </Reveal>
        <figure className="panel film">
          <video autoPlay muted loop playsInline preload="metadata" poster="/utter-demo-poster.jpg">
            <source src="/utter-demo.mp4" type="video/mp4" />
          </video>
        </figure>
      </section>

      {/* Straight after the film: what was measured, drawn so it can be read at a glance. */}
      <section className="wrap block" id="measured">
        <Reveal className="block-head split">
          <h2>Measured, not promised.</h2>
          <p>
            Every number here was timed on one ordinary laptop: a MacBook with an M4 chip and 16 GB of memory.
            Nothing was sent to a server to get them.
          </p>
        </Reveal>

        <div className="charts">
          <Reveal className="panel chart wide">
            <span className="chart-kicker">Turning speech into text</span>
            <p className="chart-claim">An 8-second sentence is transcribed in about a tenth of a second.</p>
            <Bars rows={transcription.map((row) => ({ label: row.label, value: row.seconds, note: row.note }))} max={8.2} unit="s" accentLast />
          </Reveal>

          <Reveal className="panel chart">
            <span className="chart-kicker">Speaking against typing</span>
            <p className="chart-claim">About three times the words per minute.</p>
            <Bars rows={pace.map((row) => ({ label: row.label, value: row.words, note: row.note }))} max={129} unit="wpm" accentLast />
          </Reveal>

          <Reveal className="panel chart wide">
            <span className="chart-kicker">Cleanup on 28 test sentences</span>
            <p className="chart-claim">22 come out right with the default model, 26 with the larger one.</p>
            <ul className="dots-chart">
              {accuracy.map((row) => (
                <li key={row.label}>
                  <span className="bar-label">{row.label}</span>
                  <span className="dots" role="img" aria-label={`${row.right} right, ${row.untouched} left as said, ${row.wrong} wrong`}>
                    {Array.from({ length: row.right }, (_, index) => <i key={`r${index}`} className="dot right" />)}
                    {Array.from({ length: row.untouched }, (_, index) => <i key={`u${index}`} className="dot untouched" />)}
                    {Array.from({ length: row.wrong }, (_, index) => <i key={`w${index}`} className="dot wrong" />)}
                  </span>
                  <span className="bar-note">
                    {row.right} right, {row.untouched} left as said, {row.wrong} wrong
                  </span>
                </li>
              ))}
            </ul>
            <p className="chart-key">
              <span><i className="dot right" /> Cleaned up correctly</span>
              <span><i className="dot untouched" /> Typed exactly as said</span>
              <span><i className="dot wrong" /> Changed wrongly</span>
            </p>
          </Reveal>

          <Reveal className="panel chart">
            <span className="chart-kicker">Time to clean up one sentence</span>
            <p className="chart-claim">Under a second with the default model.</p>
            <Bars rows={cleanupTime.map((row) => ({ label: row.label, value: row.seconds, note: row.note }))} max={2.3} unit="s" />
          </Reveal>
        </div>
        <p className="fine wide">
          The cleanup test is 28 sentences, four of them taken from real dictation, so treat it as a check, not
          a benchmark. Sentences that need no cleanup skip the model and are typed straight away. Typing speed is
          a general figure, not something we measured.
        </p>
      </section>

      {/* What is in the app, one panel each, laid out like the charts above. */}
      <section className="wrap block" id="app">
        <Reveal className="block-head split">
          <h2>Everything in one window.</h2>
          <p>
            Pick your models, see what they cost your Mac, and change how Utter looks and behaves. Nothing is
            hidden behind a terminal.
          </p>
        </Reveal>

        <div className="charts">
          <Reveal className="panel chart wide">
            <span className="chart-kicker">Models</span>
            <p className="chart-claim">Every model on the same card.</p>
            <p className="feature-text">
              Speech and cleanup each get a tab. Every model shows its download size, the memory it takes while
              loaded, and how fast and accurate it is, so you can choose at a glance. Delete the ones you no
              longer use.
            </p>
            <dl className="spec" aria-label="Parakeet, as the Models page shows it">
              <dt className="spec-title">Parakeet <span className="spec-badge">In use</span></dt>
              {card.map(([label, value]) => (
                <div key={label}>
                  <dt>{label}</dt>
                  <dd>{value}</dd>
                </div>
              ))}
            </dl>
          </Reveal>

          <Reveal className="panel chart">
            <span className="chart-kicker">Hugging Face</span>
            <p className="chart-claim">Add any model, and know first how it will run.</p>
            <p className="feature-text">
              Paste a model's name or link. Utter reads its size and type and weighs them against your Mac's chip
              and memory: runs well, runs but leaves little room, or too big. If it is not a speech or text
              model, an image generator say, it tells you that instead of downloading it.
            </p>
          </Reveal>

          <Reveal className="panel chart">
            <span className="chart-kicker">Default setup</span>
            <p className="chart-claim">One click back to what works.</p>
            <p className="feature-text">
              Utter knows which models suit your Mac. On a 16 GB M4 that is Parakeet for speech and Qwen3 1.7B
              for cleanup. Try others freely: the Models page shows when you have changed them and takes you
              back in one click.
            </p>
          </Reveal>

          <Reveal className="panel chart wide">
            <span className="chart-kicker">Your Mac</span>
            <p className="chart-claim">See what it costs your Mac.</p>
            <p className="feature-text">
              The System page shows your chip, cores and memory, live memory and processor use, and how much of
              it Utter's models take. Choose how long they stay loaded after you dictate, or free the memory
              straight away.
            </p>
          </Reveal>

          <Reveal className="panel chart wide">
            <span className="chart-kicker">While you speak</span>
            <p className="chart-claim">Words appear as you say them.</p>
            <p className="feature-text">
              The indicator shows the live transcript, so you can see it is hearing you. A long dictation is
              transcribed in pieces at your pauses, so the text is ready moments after you let go. Start
              talking while a model is still loading and nothing is lost.
            </p>
          </Reveal>

          <Reveal className="panel chart">
            <span className="chart-kicker">Always there</span>
            <p className="chart-claim">A small pill that waits for you.</p>
            <p className="feature-text">
              When you are not dictating, a small pill sits by the notch. Hover it for a reminder of the key, or
              click it to dictate hands-free. Light or dark, to match your Mac or your taste.
            </p>
          </Reveal>
        </div>
      </section>

      <section className="wrap block" id="speech">
        <Reveal className="block-head split">
          <h2>Three ways to hear you.</h2>
          <p>
            Every speech model runs on your Mac. Apple Speech is already there; Parakeet and Qwen3-ASR download
            once and then work offline.
          </p>
        </Reveal>
        <Reveal as="ul" className="rows four" step={60}>
          <li className="rows-head" aria-hidden="true">
            <span>Model</span>
            <span>Download</span>
            <span>Memory</span>
            <span>Good for</span>
          </li>
          {speechModels.map(([name, size, memory, note]) => (
            <li key={name}>
              <span>{name}</span>
              <span className="value">{size}</span>
              <span className="value">{memory}</span>
              <span className="note">{note}</span>
            </li>
          ))}
        </Reveal>
      </section>

      {/* How the usual way works, and how this one does. */}
      <section className="wrap block" id="compare">
        <Reveal className="block-head split">
          <h2>Where your words go.</h2>
          <p>
            Most dictation apps record you, send the audio to their servers, and send text back. Utter does
            the whole job on the machine in front of you.
          </p>
        </Reveal>

        <Reveal className="routes" step={120}>
          <div className="route">
            <span className="route-name">Cloud dictation</span>
            <ol>
              <li>Your voice</li>
              <li className="away">The internet</li>
              <li className="away">Their servers</li>
              <li className="away">The internet</li>
              <li>Your text</li>
            </ol>
          </div>
          <div className="route ours">
            <span className="route-name">Utter</span>
            <ol>
              <li>Your voice</li>
              <li className="here">Your Mac</li>
              <li>Your text</li>
            </ol>
          </div>
        </Reveal>

        <Reveal className="compare" step={50}>
          <div className="compare-row compare-head">
            <span />
            <span>Cloud dictation apps</span>
            <span>Dictation built into macOS</span>
            <span>Utter</span>
          </div>
          {compare.map(([what, cloud, builtIn, utter]) => (
            <div className="compare-row" key={what}>
              <span>{what}</span>
              <span>{cloud}</span>
              <span>{builtIn}</span>
              <span className="us">{utter}</span>
            </div>
          ))}
        </Reveal>
      </section>

      {/* The argument, lit word by word as it is read, beside the correction happening on a loop. */}
      <section className="wrap statement">
        <ScrubText
          className="statement-text"
          paragraphs={[
            "Nobody speaks in finished sentences. You start, stop, pick the wrong name, and fix it three words later.",
            "Ordinary dictation types all of that. Utter types the sentence you ended up meaning, and it does it without sending a word off your Mac.",
          ]}
        />
        <div className="panel statement-panel" aria-hidden="true">
          <div className="demo">
            <span className="demo-label">You say</span>
            <p className="demo-line">
              Send it to <span className="demo-cut">Rahul, no actually send it to&nbsp;</span>Priya.
            </p>
            <span className="demo-label">Utter types</span>
            <p className="demo-result">Send it to Priya.</p>
          </div>
        </div>
      </section>

      <section className="wrap block">
        <Reveal className="block-head">
          <h2>Three movements, no settings.</h2>
        </Reveal>
        <Steps />
      </section>

      <section className="wrap">
        <Reveal className="panel closing" step={90}>
          <h2>Free, and open source.</h2>
          <p>No account, no subscription, no word limit. Read the code, or just use it.</p>
          <div className="actions">
            <a className="cap-button light" href={downloadUrl}>
              Download .dmg <span className="version">({version})</span>
            </a>
            <a className="cap-button ghost" href={githubUrl} target="_blank" rel="noreferrer">
              GitHub
            </a>
          </div>
          <p className="closing-note">
            For macOS 15 or later on Apple silicon. Utter is not yet notarized by Apple, so the first time you
            open it, go to System Settings, then Privacy &amp; Security, and choose Open Anyway.
          </p>
        </Reveal>
      </section>
    </main>
  );
}
