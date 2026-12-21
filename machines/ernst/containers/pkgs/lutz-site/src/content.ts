// Every word on the site, in both languages. The pages are layout only.
//
// Facts here are the CV's (~/goclan/Beruf/LinkedIn/cv/cv_it_de.typ) and the
// public repositories'. Change a number in one place, change it in the other.

export type Lang = "de" | "en";

export interface Project {
  name: string;
  url: string;
  blurb: string;
  tags: string[];
}

export interface Focus {
  title: string;
  roles: string;
  text: string;
  proof: string[];
}

export interface Station {
  when: string;
  title: string;
  org: string;
  points?: string[];
}

const github = "https://github.com/lutzgo";

const common = {
  name: "Lutz Go",
  email: "lutz@goclan.org",
  github,
  linkedin: "https://www.linkedin.com/in/lutzgo",
  photo: "/lutz-go",
  cv: "/lebenslauf-lutz-go.pdf",
  // Impressum and Datenschutz. German law (§ 5 DDG, § 18 MStV) wants a full postal address here.
  postalAddress: ["Aachener Str. 48", "40223 Düsseldorf"],
};

const de = {
  ...common,
  lang: "de" as Lang,
  htmlTitle: "Lutz Go – Platform & DevOps, IT-Training, Wissenschaftskommunikation",
  description:
    "Lutz Go aus Düsseldorf: Platform und DevOps Engineering, IT-Training und Fortbildung, Wissenschafts- und Nachhaltigkeitskommunikation.",
  nav: { focus: "Schwerpunkte", about: "Profil", work: "Erfahrung", projects: "Projekte", skills: "Kenntnisse", contact: "Kontakt" },
  otherLang: { label: "English", href: "/en/" },
  eyebrow: "Düsseldorf · Platform & DevOps · IT-Training · Wissenschaftskommunikation",
  role: "Technik bauen – und so erklären, dass Menschen sie nutzen.",
  intro:
    "Ich arbeite an der Schnittstelle von Technik, Bildung und Wissenschaftskommunikation: Ich baue und betreibe Linux- und Container-Infrastruktur, bilde Lehrkräfte fort und habe fast zehn Jahre als Wissenschaftsjournalist komplexe Themen für ein breites Publikum aufbereitet.",
  ctaCv: "Lebenslauf (PDF)",
  ctaMail: "E-Mail schreiben",
  stats: [
    { value: "740", label: "Nutzer:innen auf der Schulplattform" },
    { value: "~20", label: "selbst betriebene Dienste, alles als Code" },
    { value: "10", label: "Jahre Unterricht und Fortbildung" },
    { value: "9", label: "Jahre Wissenschaftsjournalismus" },
  ],
  focusTitle: "Schwerpunkte",
  focusLead: "Vier Felder, in denen ich arbeite – mit Belegen, nicht nur Behauptungen.",
  focus: [
    {
      title: "Platform & DevOps",
      roles: "Platform Engineer · DevOps Engineer · IT-Betrieb",
      text: "Linux- und Container-Infrastruktur deklarativ aufbauen, automatisieren, überwachen und sicher betreiben.",
      proof: ["Schulplattform für 740 Nutzer:innen", "Infrastruktur als Code, öffentlich auf GitHub", "SSO, Monitoring, lokale KI"],
    },
    {
      title: "IT-Training & Enablement",
      roles: "IT Trainer · Technische Schulung · Fortbildung",
      text: "Menschen befähigen, neue Werkzeuge wirklich zu nutzen – vom Informatikunterricht bis zur Lehrkräftefortbildung.",
      proof: ["Moderator im Kompetenzteam der Bezirksregierung", "Digitale Fortbildungen an der Ruhr-Universität Bochum", "Informatik bis zum Abitur"],
    },
    {
      title: "Wissenschafts\u00ADkommunikation",
      roles: "Science Communicator · Redaktion · Content",
      text: "Forschung und Technik recherchieren, verständlich aufschreiben und für ganz unterschiedliche Zielgruppen aufbereiten.",
      proof: ["WAZ, Evonik-Konzernredaktion, WDR Wissen", "Aufbau des WDR-Wissen-Webportals", "Mitautor eines Sammelbands (2023)"],
    },
    {
      title: "Nachhaltigkeits\u00ADkommunikation",
      roles: "Sustainability Communications",
      text: "Als Biologe und Chemiker Umwelt- und Klimathemen fachlich fundiert so vermitteln, dass Menschen sie verstehen und danach handeln.",
      proof: ["M.Ed. Biologie & Chemie", "Unternehmenskommunikation in der Chemieindustrie", "Gefahrstoff- und Risikobewertung"],
    },
  ] as Focus[],
  aboutTitle: "Profil",
  about: [
    "Angefangen habe ich als Wissenschafts- und Kulturjournalist: fast zehn Jahre für die WAZ, die Evonik-Konzernredaktion und das Webportal von WDR Wissen. Danach wurde ich Lehrer für Biologie, Chemie und Informatik – und während der Pandemie hing der Distanzunterricht meiner Schule an einer Plattform, die ich neben dem Unterricht geplant, aufgebaut und betrieben habe: Moodle, Nextcloud, BigBlueButton, Jitsi, Matrix und E-Mail für rund 740 Nutzerinnen und Nutzer.",
    "Seitdem betreibe ich privat eine deutlich größere Umgebung – deklarativ, versioniert, getestet und dokumentiert, mit Single Sign-on, Monitoring und KI-Assistenten, deren Daten das Haus nicht verlassen. Mich interessieren Systeme, die wiederkehrende Probleme dauerhaft abschaffen, statt sie immer wieder zu lösen.",
    "Was all das verbindet: komplexe Systeme schnell verstehen und so vermitteln, dass Menschen ohne Fachhintergrund sie verstehen und nutzen. Ich suche Aufgaben, in denen das zusammenkommt – Platform- oder DevOps-Engineering, technische Schulung und Enablement oder Wissenschafts- und Nachhaltigkeitskommunikation.",
  ],
  workTitle: "Erfahrung",
  work: [
    {
      when: "seit 2026",
      title: "Infrastruktur als Code – „clanarchy“",
      org: "Eigenprojekt · Homeserver und vier Clients",
      points: [
        "Fünf NixOS-Maschinen (clan-core), reproduzierbare Builds und Rollbacks.",
        "Rund 20 containerisierte Dienste in getrennten VLANs hinter Traefik, Authelia (SSO, 2FA) und CrowdSec.",
        "Prometheus, Grafana und Alertmanager; CI und VM-Tests vor jedem Ausrollen.",
        "Lokale KI: Sprachmodelle auf eigener GPU, Open WebUI und Assistenz-Agenten pro Person mit Werkzeugen über MCP.",
      ],
    },
    {
      when: "2020 – 2022",
      title: "IT-Infrastruktur-Administration",
      org: "Städtisches Wim-Wenders-Gymnasium, Düsseldorf · Hetzner Cloud",
      points: [
        "Linux- und Docker-Plattform für rund 740 Nutzer:innen, Grundlage des Distanzunterrichts.",
        "Betrieb von Moodle, Nextcloud, BigBlueButton, Jitsi, Matrix und E-Mail.",
        "Geplante Migration auf eine hochverfügbare k3s-Architektur.",
      ],
    },
    { when: "seit 2018", title: "Studienrat – Informatik, Biologie, Chemie", org: "Comenius- und Wim-Wenders-Gymnasium, Düsseldorf" },
    {
      when: "2022 – 2025",
      title: "Moderator Lehrkräftefortbildung",
      org: "Kompetenzteam Biologie Sek. II, Bezirksregierung Düsseldorf",
      points: ["Fortbildungen für Biologielehrkräfte im ganzen Regierungsbezirk konzipiert und durchgeführt."],
    },
    {
      when: "2014 – 2016",
      title: "Wissenschaftliche Hilfskraft – Didaktik der Chemie",
      org: "Ruhr-Universität Bochum",
      points: [
        "Lehrkräftefortbildungen zu Videos und interaktiven H5P-Inhalten im naturwissenschaftlichen Unterricht mitkonzipiert und moderiert.",
        "Moderation der interaktiven Ausstellung „Solvation Science“ (2017); Mitautor im Sammelband NeDiChe-Treff 2021.",
      ],
    },
    {
      when: "2006 – 2015",
      title: "Wissenschafts- und Kulturjournalist",
      org: "WAZ (Bochum) · Evonik-Konzernredaktion (Essen) · WDR Wissen (Dortmund)",
      points: [
        "Recherche und Texte für Tageszeitung, Unternehmenskommunikation und öffentlich-rechtlichen Rundfunk.",
        "Mitarbeit am Aufbau des WDR-Wissen-Webportals; Praktika bei „Planet Wissen“ (WDR/SWR) und der Aachener Zeitung.",
      ],
    },
  ] as Station[],
  projectsTitle: "Projekte",
  projectsLead: "Alles öffentlich auf GitHub – inklusive der Fehler und wie sie behoben wurden.",
  featured: {
    name: "clanarchy",
    url: `${github}/clanarchy`,
    kicker: "Hauptprojekt",
    blurb:
      "Meine gesamte Infrastruktur als ein Nix-Flake: zwei Laptops, ein Steam Deck, ein Familienlaptop und ein Homeserver mit NAS, VMs, GPU und rund zwanzig Diensten. Jede Änderung läuft über einen Pull Request, wird für alle Maschinen geprüft und in VM-Tests gestartet, bevor sie ausgerollt wird. Diese Seite wird übrigens auch daraus gebaut und ausgeliefert.",
    highlights: [
      "Traefik-Ingress mit zwei unabhängigen Toren: Entrypoint und öffentliches DNS; ein Router ohne Entrypoint bricht den Build.",
      "Single Sign-on mit Zwei-Faktor-Anmeldung, Angriffserkennung mit CrowdSec.",
      "Monitoring mit Prometheus, Grafana und Alertmanager, Benachrichtigung per ntfy.",
      "Lokale KI ohne Cloud-Anbieter: llama.cpp auf eigener GPU, Agenten pro Person mit Werkzeugen über MCP.",
      "Secrets verschlüsselt im Repository (sops/age, YubiKey), nie im Klartext.",
      "Störungen bis zur Ursache dokumentiert, vom überhitzten Storage-Controller bis zum unbegrenzt wachsenden Exporter.",
    ],
    tags: ["NixOS", "clan-core", "systemd-nspawn", "Traefik", "Authelia", "CrowdSec", "Prometheus", "Grafana", "ZFS", "GitHub Actions"],
  },
  projects: [
    {
      name: "teachery",
      url: `${github}/teachery`,
      blurb: "KI-gestütztes Planungswerkzeug für Lehrkräfte in NRW: Unterrichtsplanung, Arbeitsblätter und Folien, veröffentlicht als Starlight-Seite.",
      tags: ["CLI", "LLM", "Starlight"],
    },
    {
      name: "Home-Assistant-Add-ons",
      url: `${github}/appflowy-ha-addon`,
      blurb: "Selbst gehostete Dienste als Home-Assistant-Add-ons verpackt: AppFlowy Cloud (PostgreSQL, Redis, MinIO, GoTrue, Nginx in einem Container), Docmost und Anytype.",
      tags: ["Container", "PostgreSQL", "Home Assistant"],
    },
    {
      name: "mars-mission-academy",
      url: `${github}/mars-mission-academy`,
      blurb: "Programmierkurs Java mit BlueJ für die Oberstufe – als Mission zum Mars erzählt.",
      tags: ["Java", "Didaktik"],
    },
    {
      name: "ChemieVersuche",
      url: `${github}/ChemieVersuche`,
      blurb: "Schulversuche für den Chemieunterricht als Schritt-für-Schritt-Anleitungen, gebaut als Docusaurus-Seite.",
      tags: ["Docusaurus", "Dokumentation"],
    },
    {
      name: "govim",
      url: `${github}/govim`,
      blurb: "Neovim-Konfiguration als Nix-Flake mit zwei Varianten: minimal für Server, vollständige IDE für den Alltag.",
      tags: ["Nix", "Neovim"],
    },
  ] as Project[],
  skillsTitle: "Kenntnisse",
  skills: [
    { group: "Betrieb", items: ["Linux (NixOS, Ubuntu)", "systemd", "Docker", "systemd-nspawn", "Kubernetes / k3s (Grundlagen)"] },
    { group: "Automatisierung", items: ["Nix / NixOS", "Ansible", "Git", "CI/CD (GitHub Actions)", "Bash", "Python"] },
    { group: "Beobachtbarkeit & Sicherheit", items: ["Prometheus", "Grafana", "Alertmanager", "Traefik", "Authelia / OIDC", "CrowdSec", "sops / age"] },
    { group: "KI & Web", items: ["Lokale LLMs (llama.cpp)", "Open WebUI", "Agenten / MCP", "Astro", "TypeScript"] },
    { group: "Anwendungen", items: ["Moodle", "Nextcloud", "BigBlueButton", "Matrix", "PostgreSQL"] },
  ],
  contactTitle: "Kontakt",
  contactText: "Am schnellsten per E-Mail. Den ausführlichen Lebenslauf gibt es als PDF.",
  footer: { imprint: "Impressum", privacy: "Datenschutz", built: "Gebaut mit Astro, ausgeliefert aus dem eigenen Homelab." },
  imprintHref: "/impressum/",
  privacyHref: "/datenschutz/",
};

const en: typeof de = {
  ...common,
  lang: "en",
  cv: "/cv-lutz-go-en.pdf",
  htmlTitle: "Lutz Go – Platform & DevOps, IT training, science communication",
  description:
    "Lutz Go from Düsseldorf: platform and DevOps engineering, IT training and enablement, science and sustainability communication.",
  nav: { focus: "Focus", about: "About", work: "Experience", projects: "Projects", skills: "Skills", contact: "Contact" },
  otherLang: { label: "Deutsch", href: "/" },
  eyebrow: "Düsseldorf · Platform & DevOps · IT training · Science communication",
  role: "Building technology – and explaining it so people use it.",
  intro:
    "I work where technology, education and science communication meet: I build and run Linux and container infrastructure, train teachers, and spent almost ten years as a science journalist making complex subjects clear to a wide audience.",
  ctaCv: "CV (PDF)",
  ctaMail: "Send an email",
  stats: [
    { value: "740", label: "users on the school platform" },
    { value: "~20", label: "self-hosted services, all as code" },
    { value: "10", label: "years of teaching and teacher training" },
    { value: "9", label: "years of science journalism" },
  ],
  focusTitle: "Focus",
  focusLead: "Four fields I work in – with evidence, not just claims.",
  focus: [
    {
      title: "Platform & DevOps",
      roles: "Platform engineer · DevOps engineer · IT operations",
      text: "Building, automating, monitoring and securely running Linux and container infrastructure, declaratively.",
      proof: ["School platform for 740 users", "Infrastructure as code, public on GitHub", "SSO, monitoring, local AI"],
    },
    {
      title: "IT training & enablement",
      roles: "IT trainer · Technical training · Teacher training",
      text: "Helping people actually use new tools – from computer science lessons to in-service teacher training.",
      proof: ["Moderator in a state teacher-training team", "Online training formats at Ruhr-Universität Bochum", "Computer science up to Abitur"],
    },
    {
      title: "Science communication",
      roles: "Science communicator · Editorial · Content",
      text: "Researching science and technology, writing about it clearly and adapting it for very different audiences.",
      proof: ["WAZ, Evonik corporate newsroom, WDR Wissen", "Helped build the WDR Wissen web portal", "Co-author of an edited volume (2023)"],
    },
    {
      title: "Sustainability communication",
      roles: "Sustainability communications",
      text: "As a biologist and chemist, explaining environmental and climate topics with scientific grounding, so people understand them and act on them.",
      proof: ["M.Ed. biology & chemistry", "Corporate communications in the chemical industry", "Hazardous-substance and risk assessment"],
    },
  ],
  aboutTitle: "About",
  about: [
    "I started out as a science and culture journalist: almost ten years for the WAZ daily, Evonik's corporate newsroom and the WDR Wissen web portal. Then I became a teacher of biology, chemistry and computer science – and during the pandemic my school's remote teaching ran on a platform I planned, built and operated alongside my teaching: Moodle, Nextcloud, BigBlueButton, Jitsi, Matrix and email for about 740 users.",
    "Since then I have been running a much larger environment of my own – declarative, versioned, tested and documented, with single sign-on, monitoring and AI assistants whose data never leaves the house. I care about systems that remove recurring problems for good instead of solving them again and again.",
    "What connects all of this: understanding complex systems quickly and explaining them so that people without a specialist background understand and use them. I am looking for work where that comes together – platform or DevOps engineering, technical training and enablement, or science and sustainability communication.",
  ],
  workTitle: "Experience",
  work: [
    {
      when: "since 2026",
      title: "Infrastructure as code – “clanarchy”",
      org: "Personal project · home server and four clients",
      points: [
        "Five NixOS machines (clan-core) with reproducible builds and rollbacks.",
        "About 20 containerised services on separate VLANs behind Traefik, Authelia (SSO, 2FA) and CrowdSec.",
        "Prometheus, Grafana and Alertmanager; CI and VM tests before every rollout.",
        "Local AI: language models on my own GPU, Open WebUI and per-person assistant agents with tools over MCP.",
      ],
    },
    {
      when: "2020 – 2022",
      title: "IT infrastructure administration",
      org: "Wim-Wenders-Gymnasium, Düsseldorf · Hetzner Cloud",
      points: [
        "Linux and Docker platform for about 740 users, the backbone of remote teaching.",
        "Ran Moodle, Nextcloud, BigBlueButton, Jitsi, Matrix and email.",
        "Planned a migration to a high-availability k3s architecture.",
      ],
    },
    { when: "since 2018", title: "Tenured teacher – computer science, biology, chemistry", org: "Comenius- and Wim-Wenders-Gymnasium, Düsseldorf" },
    {
      when: "2022 – 2025",
      title: "Moderator, state teacher training",
      org: "Kompetenzteam Biologie Sek. II, Bezirksregierung Düsseldorf",
      points: ["Designed and delivered in-service training for biology teachers across the district."],
    },
    {
      when: "2014 – 2016",
      title: "Research assistant – chemistry education",
      org: "Ruhr-Universität Bochum",
      points: [
        "Co-designed and moderated teacher training on video and interactive H5P content in science teaching.",
        "Moderated the interactive exhibition “Solvation Science” (2017); co-author in the NeDiChe-Treff 2021 volume.",
      ],
    },
    {
      when: "2006 – 2015",
      title: "Science and culture journalist",
      org: "WAZ (Bochum) · Evonik corporate newsroom (Essen) · WDR Wissen (Dortmund)",
      points: [
        "Research and writing for a daily newspaper, corporate communications and public broadcasting.",
        "Helped build the WDR Wissen web portal; internships at “Planet Wissen” (WDR/SWR) and Aachener Zeitung.",
      ],
    },
  ],
  projectsTitle: "Projects",
  projectsLead: "All public on GitHub – including the mistakes and how they were fixed.",
  featured: {
    name: "clanarchy",
    url: `${github}/clanarchy`,
    kicker: "Main project",
    blurb:
      "My whole infrastructure as one Nix flake: two laptops, a Steam Deck, a family laptop and a home server with NAS, VMs, a GPU and about twenty services. Every change goes through a pull request, is evaluated for every machine and booted in VM tests before it is rolled out. This site is built and served from it, too.",
    highlights: [
      "Traefik ingress with two independent gates – entrypoint and public DNS; a router without an entrypoint fails the build.",
      "Single sign-on with two-factor login, intrusion detection with CrowdSec.",
      "Monitoring with Prometheus, Grafana and Alertmanager, alerts via ntfy.",
      "Local AI without cloud providers: llama.cpp on my own GPU, per-person agents with tools over MCP.",
      "Secrets encrypted in the repository (sops/age, YubiKey), never in plain text.",
      "Incidents documented down to the cause, from an overheating storage controller to an exporter that grew without bound.",
    ],
    tags: ["NixOS", "clan-core", "systemd-nspawn", "Traefik", "Authelia", "CrowdSec", "Prometheus", "Grafana", "ZFS", "GitHub Actions"],
  },
  projects: [
    {
      name: "teachery",
      url: `${github}/teachery`,
      blurb: "AI-assisted planning tool for teachers in North Rhine-Westphalia: lesson plans, worksheets and slides, published as a Starlight site.",
      tags: ["CLI", "LLM", "Starlight"],
    },
    {
      name: "Home Assistant add-ons",
      url: `${github}/appflowy-ha-addon`,
      blurb: "Self-hosted services packaged as Home Assistant add-ons: AppFlowy Cloud (PostgreSQL, Redis, MinIO, GoTrue and Nginx in one container), Docmost and Anytype.",
      tags: ["Containers", "PostgreSQL", "Home Assistant"],
    },
    {
      name: "mars-mission-academy",
      url: `${github}/mars-mission-academy`,
      blurb: "A Java course with BlueJ for upper secondary students, told as a mission to Mars (German).",
      tags: ["Java", "Teaching"],
    },
    {
      name: "ChemieVersuche",
      url: `${github}/ChemieVersuche`,
      blurb: "School chemistry experiments as step-by-step instructions, built as a Docusaurus site (German).",
      tags: ["Docusaurus", "Documentation"],
    },
    {
      name: "govim",
      url: `${github}/govim`,
      blurb: "Neovim configuration as a Nix flake in two variants: minimal for servers, a full IDE for daily work.",
      tags: ["Nix", "Neovim"],
    },
  ],
  skillsTitle: "Skills",
  skills: [
    { group: "Operations", items: ["Linux (NixOS, Ubuntu)", "systemd", "Docker", "systemd-nspawn", "Kubernetes / k3s (basics)"] },
    { group: "Automation", items: ["Nix / NixOS", "Ansible", "Git", "CI/CD (GitHub Actions)", "Bash", "Python"] },
    { group: "Observability & security", items: ["Prometheus", "Grafana", "Alertmanager", "Traefik", "Authelia / OIDC", "CrowdSec", "sops / age"] },
    { group: "AI & web", items: ["Local LLMs (llama.cpp)", "Open WebUI", "Agents / MCP", "Astro", "TypeScript"] },
    { group: "Applications", items: ["Moodle", "Nextcloud", "BigBlueButton", "Matrix", "PostgreSQL"] },
  ],
  contactTitle: "Contact",
  contactText: "Email is quickest. The full CV is available as a PDF.",
  footer: { imprint: "Legal notice", privacy: "Privacy", built: "Built with Astro, served from my own homelab." },
  imprintHref: "/impressum/",
  privacyHref: "/datenschutz/",
};

export const content = { de, en };
export type Content = typeof de;
