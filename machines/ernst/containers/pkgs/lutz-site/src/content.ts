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
  htmlTitle: "Lutz Go – IT-Infrastruktur, Digitalisierung, Bildung",
  description:
    "Lutz Go: IT-Infrastruktur und Digitalisierung, Infrastruktur als Code, lokale KI – Informatiklehrer und Fortbildner in Düsseldorf.",
  nav: { about: "Profil", work: "Erfahrung", projects: "Projekte", skills: "Kenntnisse", contact: "Kontakt" },
  otherLang: { label: "English", href: "/en/" },
  eyebrow: "Düsseldorf · IT-Infrastruktur · Digitalisierung · Bildung",
  role: "Digitale Infrastruktur, die Menschen wirklich nutzen können.",
  intro:
    "Ich bin Naturwissenschaftler und Informatiklehrer und baue IT-Infrastruktur von der Architektur bis zum stabilen Betrieb: früher die Plattform einer Schule mit rund 740 Nutzerinnen und Nutzern, heute eine Infrastruktur aus fünf Maschinen – vollständig als Code, mit lokal betriebener KI.",
  ctaCv: "Lebenslauf (PDF)",
  ctaMail: "E-Mail schreiben",
  stats: [
    { value: "740", label: "Nutzer:innen auf der Schulplattform" },
    { value: "5", label: "Maschinen, deklarativ als Code" },
    { value: "~20", label: "containerisierte Dienste" },
    { value: "700+", label: "Pull Requests seit Februar 2026" },
  ],
  aboutTitle: "Profil",
  about: [
    "Während der Pandemie hing der Distanzunterricht meiner Schule an einer Plattform, die ich neben dem Unterricht geplant, aufgebaut und betrieben habe: Moodle, Nextcloud, BigBlueButton, Jitsi, Matrix und E-Mail in der Hetzner Cloud, für rund 40 Lehrkräfte und 700 Schülerinnen und Schüler.",
    "Seitdem betreibe ich privat eine deutlich größere Umgebung – deklarativ, versioniert, getestet und dokumentiert, mit Single Sign-on, Monitoring und KI-Assistenten, deren Daten das Haus nicht verlassen. Mich interessieren Systeme, die wiederkehrende Probleme dauerhaft abschaffen, statt sie immer wieder zu lösen.",
    "Zehn Jahre Unterricht, Lehrkräftefortbildung und davor Wissenschaftsjournalismus haben mich darin geübt, komplexe Systeme schnell zu verstehen und so zu vermitteln, dass auch Menschen ohne IT-Hintergrund sie gern nutzen.",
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
    { when: "2022 – 2025", title: "Moderator Lehrkräftefortbildung", org: "Kompetenzteam Biologie Sek. II, Bezirksregierung Düsseldorf" },
    { when: "2006 – 2015", title: "Wissenschafts- und Kulturjournalist", org: "WAZ · Evonik Konzernredaktion · WDR Wissen" },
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
  htmlTitle: "Lutz Go – IT infrastructure, digitalisation, education",
  description:
    "Lutz Go: IT infrastructure and digitalisation, infrastructure as code, local AI – computer science teacher and trainer in Düsseldorf, Germany.",
  nav: { about: "About", work: "Experience", projects: "Projects", skills: "Skills", contact: "Contact" },
  otherLang: { label: "Deutsch", href: "/" },
  eyebrow: "Düsseldorf · IT infrastructure · Digitalisation · Education",
  role: "Digital infrastructure that people can actually use.",
  intro:
    "I am a scientist and computer science teacher who builds IT infrastructure from architecture to stable operation: first a school's platform for about 740 users, now an infrastructure of five machines – entirely as code, with locally run AI.",
  ctaCv: "CV (PDF, German)",
  ctaMail: "Send an email",
  stats: [
    { value: "740", label: "users on the school platform" },
    { value: "5", label: "machines, declared as code" },
    { value: "~20", label: "containerised services" },
    { value: "700+", label: "pull requests since February 2026" },
  ],
  aboutTitle: "About",
  about: [
    "During the pandemic my school's remote teaching ran on a platform I planned, built and operated alongside my teaching job: Moodle, Nextcloud, BigBlueButton, Jitsi, Matrix and email on Hetzner Cloud, for about 40 teachers and 700 students.",
    "Since then I have been running a much larger environment of my own – declarative, versioned, tested and documented, with single sign-on, monitoring and AI assistants whose data never leaves the house. I care about systems that remove recurring problems for good instead of solving them again and again.",
    "Ten years of teaching, teacher training and, before that, science journalism have taught me to understand complex systems quickly and to explain them so that people without an IT background are glad to use them.",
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
    { when: "2022 – 2025", title: "Moderator, state teacher training", org: "Kompetenzteam Biologie Sek. II, Bezirksregierung Düsseldorf" },
    { when: "2006 – 2015", title: "Science and culture journalist", org: "WAZ · Evonik corporate newsroom · WDR Wissen" },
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
  contactText: "Email is quickest. The full CV is available as a PDF (in German).",
  footer: { imprint: "Legal notice", privacy: "Privacy", built: "Built with Astro, served from my own homelab." },
  imprintHref: "/impressum/",
  privacyHref: "/datenschutz/",
};

export const content = { de, en };
export type Content = typeof de;
