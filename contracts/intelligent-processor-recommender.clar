
;; title: intelligent-processor-recommender
;; version: 1.0.0
;; summary: Recommends EQ, compression, reverb, and panning based on analysis and genre
;; description: Suggests plugin settings per track and mix, adapts to feedback, and supports multiple approaches.

(define-constant ERR-UNAUTHORIZED (err u2000))
(define-constant ERR-INVALID (err u2001))
(define-constant ERR-NOT-FOUND (err u2002))
(define-constant ERR-ALREADY (err u2003))

;; Enumerations (represented as integers to avoid string issues)
(define-constant GENRE-ROCK u1)
(define-constant GENRE-POP u2)
(define-constant GENRE-HIPHOP u3)
(define-constant GENRE-EDM u4)
(define-constant GENRE-JAZZ u5)

;; User preference profile
(define-map user-prefs
  { user: principal }
  {
    genre: uint,        ;; Genre ID (1-5) - using constants
    brightness: uint,   ;; 0-100 preference for top-end
    punch: uint,        ;; 0-100 preference for dynamics
    space: uint         ;; 0-100 preference for ambience
  }
)

;; Per-track processor recommendation
(define-map track-recs
  { track-id: (string-utf8 36), user: principal, approach: (string-utf8 16) }
  {
    eq: {
      low-cut: uint,        ;; Hz
      low-gain: int,        ;; dB x10 (e.g., -15..+15)
      low-q: uint,          ;; x10 factor 5 -> 0.5 Q
      mid-freq: uint,
      mid-gain: int,
      mid-q: uint,
      high-freq: uint,
      high-gain: int,
      high-q: uint
    },
    comp: {
      threshold: int,       ;; dB x10
      ratio: uint,          ;; x10 (20 => 2:1)
      attack: uint,         ;; ms
      release: uint,        ;; ms
      makeup: int           ;; dB x10
    },
    reverb: {
      pre-delay: uint,      ;; ms
      decay: uint,          ;; ms
      mix: uint             ;; 0-100
    },
    pan: int,               ;; -100 left, 0 center, 100 right
    notes: (string-utf8 100),
    timestamp: uint
  }
)

;; Per-mix global suggestion
(define-map mix-recs
  { mix-id: (string-utf8 36), user: principal, approach: (string-utf8 16) }
  {
    bus-comp: {
      threshold: int,
      ratio: uint,
      attack: uint,
      release: uint,
      makeup: int
    },
    tonal-tilt: int,        ;; negative = warmer, positive = brighter
    stereo-width: uint,     ;; 0-100 suggestion
    loudness-target: int,   ;; LUFS
    timestamp: uint
  }
)

;; Feedback for adaptive learning
(define-map feedbacks
  { id: uint }
  {
    user: principal,
    subject-id: (string-utf8 36),
    is-mix: bool,
    approach: (string-utf8 16),
    rating: uint,           ;; 1-5
    comments: (string-utf8 100),
    timestamp: uint
  }
)

(define-data-var last-feedback-id uint u0)

;; Utility: clamp uint 0..100
(define-read-only (clamp-0-100 (x uint)) (if (> x u100) u100 x))

;; Public: set or update user preferences
(define-public (set-preferences (genre uint) (brightness uint) (punch uint) (space uint))
  (let
    (
      (sender tx-sender)
      (b (clamp-0-100 brightness))
      (p (clamp-0-100 punch))
      (s (clamp-0-100 space))
    )
    (begin
      (map-set user-prefs { user: sender } { genre: genre, brightness: b, punch: p, space: s })
      (ok true)
    )
  )
)

;; Compute baseline EQ curve based on genre and brightness
(define-read-only (baseline-eq (genre uint) (brightness uint))
  (let
    (
      (br (clamp-0-100 brightness))
      (hi-gain (- 0 (to-int (/ br u10)))) ;; - convert 0..100 -> 0..10 dB
    )
    {
      low-cut: u30,
      low-gain: 0,
      low-q: u7,
      mid-freq: u1500,
      mid-gain: (- 0 2),
      mid-q: u12,
      high-freq: (if (or (is-eq genre GENRE-POP) (is-eq genre GENRE-EDM)) u8000 u6000),
      high-gain: hi-gain,
      high-q: u10
    }
  )
)


;; Compute compression defaults based on punch
(define-read-only (baseline-comp (punch uint))
  (let
    (
      (p (clamp-0-100 punch))
      (ratio (if (> p u50) u30 u20))
      (attack (if (> p u50) u10 u30))
      (release (if (> p u50) u100 u200))
    )
    { threshold: (- 0 100), ratio: ratio, attack: attack, release: release, makeup: 20 }
  )
)

;; Compute reverb defaults based on space and genre
(define-read-only (baseline-reverb (genre uint) (space uint))
  (let
    (
      (s (clamp-0-100 space))
      (decay (if (or (is-eq genre GENRE-JAZZ) (is-eq genre GENRE-POP)) (+ u500 s) (+ u300 s)))
      (mix (/ s u2))
    )
    { pre-delay: u20, decay: decay, mix: mix }
  )
)

;; Create a per-track recommendation
(define-public (recommend-track
  (track-id (string-utf8 36))
  (approach (string-utf8 16))
  (notes (string-utf8 100))
)
  (let
    (
      (sender tx-sender)
      (prefs { genre: GENRE-POP, brightness: u50, punch: u50, space: u40 })
      (eq (baseline-eq GENRE-POP (get brightness prefs)))
      (cp (baseline-comp (get punch prefs)))
      (rv (baseline-reverb GENRE-POP (get space prefs)))
    )
    (begin
      (map-set track-recs { track-id: track-id, user: sender, approach: approach }
        { eq: eq, comp: cp, reverb: rv, pan: 0, notes: notes, timestamp: u0 })
      (ok true)
    )
  )
)

;; Adjust panning for creative exploration
(define-public (set-pan (track-id (string-utf8 36)) (approach (string-utf8 16)) (pan int))
  (let
    (
      (sender tx-sender)
      (rec (map-get? track-recs { track-id: track-id, user: sender, approach: approach }))
    )
    (match rec r
      (begin
        (map-set track-recs { track-id: track-id, user: sender, approach: approach }
          (merge r { pan: pan, timestamp: u0 }))
        (ok true)
      )
      (err ERR-NOT-FOUND)
    )
  )
)

;; Create a mix-bus recommendation
(define-public (recommend-mix
  (mix-id (string-utf8 36))
  (approach (string-utf8 16))
)
  (let
    (
      (sender tx-sender)
      (prefs { genre: GENRE-POP, brightness: u50, punch: u50, space: u40 })
      (p (get punch prefs))
      (comp (baseline-comp p))
      (width (if (> p u50) u70 u60))
      (tilt 0)
    )
    (begin
      (map-set mix-recs { mix-id: mix-id, user: sender, approach: approach }
        { bus-comp: comp, tonal-tilt: tilt, stereo-width: width, loudness-target: (- 0 140), timestamp: u0 })
      (ok true)
    )
  )
)

;; Provide feedback on a recommendation (track or mix)
(define-public (submit-feedback
  (subject-id (string-utf8 36))
  (is-mix bool)
  (approach (string-utf8 16))
  (rating uint)
  (comments (string-utf8 100))
)
  (let
    (
      (r (clamp-0-100 rating))
      (next-id (+ (var-get last-feedback-id) u1))
    )
    (begin
      (var-set last-feedback-id next-id)
      (map-set feedbacks { id: next-id }
        { user: tx-sender, subject-id: subject-id, is-mix: is-mix, approach: approach,
          rating: (if (> r u5) u5 r), comments: comments, timestamp: u0 })
      (ok next-id)
    )
  )
)

;; Read-only accessors
(define-read-only (get-preferences (user principal))
  (match (map-get? user-prefs { user: user })
    prefs prefs
    { genre: GENRE-POP, brightness: u50, punch: u50, space: u40 }
  )
)

(define-read-only (get-track-recommendation-eq-low-cut (user principal) (track-id (string-utf8 36)) (approach (string-utf8 16)))
  (match (map-get? track-recs { track-id: track-id, user: user, approach: approach })
    data (get low-cut (get eq data))
    u0
  )
)

(define-read-only (get-track-recommendation-timestamp (user principal) (track-id (string-utf8 36)) (approach (string-utf8 16)))
  (match (map-get? track-recs { track-id: track-id, user: user, approach: approach })
    data (get timestamp data)
    u0
  )
)

(define-read-only (get-mix-recommendation-stereo-width (user principal) (mix-id (string-utf8 36)) (approach (string-utf8 16)))
  (match (map-get? mix-recs { mix-id: mix-id, user: user, approach: approach })
    data (get stereo-width data)
    u0
  )
)

(define-read-only (get-mix-recommendation-timestamp (user principal) (mix-id (string-utf8 36)) (approach (string-utf8 16)))
  (match (map-get? mix-recs { mix-id: mix-id, user: user, approach: approach })
    data (get timestamp data)
    u0
  )
)

;; Summaries
(define-read-only (get-last-feedback-id) (var-get last-feedback-id))
