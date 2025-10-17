
;; title: mix-analysis-engine
;; version: 1.0.0
;; summary: Contract for analyzing audio mix characteristics
;; description: Analyzes frequency content, dynamic range, stereo width, and spectral balance of tracks.
;;              Identifies masking issues, detects phase problems, and evaluates overall mix properties.

;; Constants for frequency ranges (in Hz)
(define-constant ERR-UNAUTHORIZED (err u1000))
(define-constant ERR-INVALID-PARAMETERS (err u1001))
(define-constant ERR-NOT-FOUND (err u1002))
(define-constant ERR-ALREADY-EXISTS (err u1003))
(define-constant ERR-LIMIT-EXCEEDED (err u1004))

;; Frequency range boundaries in Hz
(define-constant SUB-BASS-MIN u20)
(define-constant SUB-BASS-MAX u60)
(define-constant BASS-MIN u60)
(define-constant BASS-MAX u250)
(define-constant LOW-MID-MIN u250)
(define-constant LOW-MID-MAX u500)
(define-constant MID-MIN u500)
(define-constant MID-MAX u2000)
(define-constant HIGH-MID-MIN u2000)
(define-constant HIGH-MID-MAX u4000)
(define-constant PRESENCE-MIN u4000)
(define-constant PRESENCE-MAX u6000)
(define-constant BRILLIANCE-MIN u6000)
(define-constant BRILLIANCE-MAX u20000)

;; Data Maps
;; Track analysis data storage
(define-map track-analysis-data
  { track-id: (string-utf8 36), user: principal }
  {
    frequency-balance: {
      sub-bass: uint,
      bass: uint,
      low-mid: uint,
      mid: uint,
      high-mid: uint,
      presence: uint,
      brilliance: uint
    },
    dynamic-range: uint,
    stereo-width: uint,
    timestamp: uint
  }
)

;; Store phase issues detected between tracks
(define-map phase-issues
  { track-pair-id: (string-utf8 73) } ;; Concatenated track IDs
  {
    severity: uint,              ;; 1-100 scale
    frequency-range-min: uint,   ;; Hz
    frequency-range-max: uint,   ;; Hz
    suggestions: (string-utf8 100)
  }
)

;; Store frequency masking issues
(define-map masking-issues
  { track-pair-id: (string-utf8 73) } ;; Concatenated track IDs
  {
    dominant-track: (string-utf8 36),
    masked-track: (string-utf8 36),
    frequency-range-min: uint,   ;; Hz
    frequency-range-max: uint,   ;; Hz
    severity: uint,              ;; 1-100 scale
    suggestions: (string-utf8 100)
  }
)

;; Overall mix analysis
(define-map mix-analysis
  { mix-id: (string-utf8 36), user: principal }
  {
    loudness-lufs: int,
    dynamic-range: uint,
    spectral-balance: {
      sub-bass: uint,
      bass: uint,
      low-mid: uint,
      mid: uint,
      high-mid: uint,
      presence: uint,
      brilliance: uint
    },
    stereo-width: uint,
    clarity-score: uint,
    timestamp: uint
  }
)

;; User permission mapping
(define-map user-permissions
  { user: principal }
  { can-analyze: bool, analyze-count: uint, max-tracks: uint }
)

;; Default permission settings (available to tx-sender only)
(define-data-var default-max-tracks uint u10)
(define-data-var default-analyze-limit uint u50)

;; Global usage statistics
(define-data-var total-analyses uint u0)
(define-data-var total-tracks uint u0)

;; Public functions

;; Register a user with the analysis engine
(define-public (register-user)
  (let
    (
      (sender tx-sender)
      (existing-perm (map-get? user-permissions { user: sender }))
    )
    (if (is-some existing-perm)
      (err ERR-ALREADY-EXISTS)
      (begin
        (map-set user-permissions
          { user: sender }
          {
            can-analyze: true,
            analyze-count: u0,
            max-tracks: (var-get default-max-tracks)
          }
        )
        (ok true)
      )
    )
  )
)

;; Submit track analysis data
(define-public (submit-track-analysis
    (track-id (string-utf8 36))
    (sub-bass uint)
    (bass uint)
    (low-mid uint)
    (mid uint)
    (high-mid uint)
    (presence uint)
    (brilliance uint)
    (dynamic-range uint)
    (stereo-width uint)
  )
  (let
    (
      (sender tx-sender)
      (user-data (default-to
                   { can-analyze: false, analyze-count: u0, max-tracks: u0 }
                   (map-get? user-permissions { user: sender })
                 ))
    )
    ;; Check permissions
    (asserts! (get can-analyze user-data) ERR-UNAUTHORIZED)
    ;; Check for valid parameters
    (asserts! (and (<= stereo-width u100) (<= sub-bass u100) (<= bass u100)
                   (<= low-mid u100) (<= mid u100) (<= high-mid u100)
                   (<= presence u100) (<= brilliance u100))
              ERR-INVALID-PARAMETERS)
    ;; Store the track analysis data
    (map-set track-analysis-data
      { track-id: track-id, user: sender }
      {
        frequency-balance: {
          sub-bass: sub-bass,
          bass: bass,
          low-mid: low-mid,
          mid: mid,
          high-mid: high-mid,
          presence: presence,
          brilliance: brilliance
        },
        dynamic-range: dynamic-range,
        stereo-width: stereo-width,
        timestamp: u0
      }
    )
    ;; Update user's analyze count
    (map-set user-permissions
      { user: sender }
      (merge user-data { analyze-count: (+ (get analyze-count user-data) u1) })
    )
    ;; Update global stats
    (var-set total-tracks (+ (var-get total-tracks) u1))
    (ok true)
  )
)

;; Analyze potential phase issues between two tracks
(define-public (analyze-phase-issues
    (track-id-1 (string-utf8 36))
    (track-id-2 (string-utf8 36))
    (severity uint)
    (frequency-min uint)
    (frequency-max uint)
    (suggestions (string-utf8 100))
  )
  (let
    (
      (sender tx-sender)
      (track-pair-id (unwrap-panic (as-max-len? (concat track-id-1 track-id-2) u73)))
      (user-data (default-to
                   { can-analyze: false, analyze-count: u0, max-tracks: u0 }
                   (map-get? user-permissions { user: sender })
                 ))
    )
    ;; Check permissions
    (asserts! (get can-analyze user-data) ERR-UNAUTHORIZED)
    ;; Check for valid parameters
    (asserts! (and (<= severity u100) (< frequency-min frequency-max)) ERR-INVALID-PARAMETERS)
    ;; Check that both tracks exist and belong to user
    (asserts! (is-some (map-get? track-analysis-data { track-id: track-id-1, user: sender }))
              ERR-NOT-FOUND)
    (asserts! (is-some (map-get? track-analysis-data { track-id: track-id-2, user: sender }))
              ERR-NOT-FOUND)
    ;; Store the phase analysis data
    (map-set phase-issues
      { track-pair-id: track-pair-id }
      {
        severity: severity,
        frequency-range-min: frequency-min,
        frequency-range-max: frequency-max,
        suggestions: suggestions
      }
    )
    (ok true)
  )
)

;; Analyze frequency masking issues between two tracks
(define-public (analyze-masking-issues
    (track-id-1 (string-utf8 36))
    (track-id-2 (string-utf8 36))
    (dominant-track (string-utf8 36))
    (masked-track (string-utf8 36))
    (frequency-min uint)
    (frequency-max uint)
    (severity uint)
    (suggestions (string-utf8 100))
  )
  (let
    (
      (sender tx-sender)
      (track-pair-id (unwrap-panic (as-max-len? (concat track-id-1 track-id-2) u73)))
      (user-data (default-to
                   { can-analyze: false, analyze-count: u0, max-tracks: u0 }
                   (map-get? user-permissions { user: sender })
                 ))
    )
    ;; Check permissions
    (asserts! (get can-analyze user-data) ERR-UNAUTHORIZED)
    ;; Check for valid parameters
    (asserts! (and (<= severity u100) (< frequency-min frequency-max)) ERR-INVALID-PARAMETERS)
    ;; Check that both tracks exist and belong to user
    (asserts! (is-some (map-get? track-analysis-data { track-id: track-id-1, user: sender }))
              ERR-NOT-FOUND)
    (asserts! (is-some (map-get? track-analysis-data { track-id: track-id-2, user: sender }))
              ERR-NOT-FOUND)
    ;; Store the masking analysis data
    (map-set masking-issues
      { track-pair-id: track-pair-id }
      {
        dominant-track: dominant-track,
        masked-track: masked-track,
        frequency-range-min: frequency-min,
        frequency-range-max: frequency-max,
        severity: severity,
        suggestions: suggestions
      }
    )
    (ok true)
  )
)

;; Submit overall mix analysis data
(define-public (submit-mix-analysis
    (mix-id (string-utf8 36))
    (loudness-lufs int)
    (dynamic-range uint)
    (sub-bass uint)
    (bass uint)
    (low-mid uint)
    (mid uint)
    (high-mid uint)
    (presence uint)
    (brilliance uint)
    (stereo-width uint)
    (clarity-score uint)
  )
  (let
    (
      (sender tx-sender)
      (user-data (default-to
                   { can-analyze: false, analyze-count: u0, max-tracks: u0 }
                   (map-get? user-permissions { user: sender })
                 ))
    )
    ;; Check permissions
    (asserts! (get can-analyze user-data) ERR-UNAUTHORIZED)
    ;; Check for valid parameters
    (asserts! (and (<= stereo-width u100) (<= clarity-score u100)
                  (<= sub-bass u100) (<= bass u100)
                  (<= low-mid u100) (<= mid u100) (<= high-mid u100)
                  (<= presence u100) (<= brilliance u100))
             ERR-INVALID-PARAMETERS)
    ;; Store the mix analysis data
    (map-set mix-analysis
      { mix-id: mix-id, user: sender }
      {
        loudness-lufs: loudness-lufs,
        dynamic-range: dynamic-range,
        spectral-balance: {
          sub-bass: sub-bass,
          bass: bass,
          low-mid: low-mid,
          mid: mid,
          high-mid: high-mid,
          presence: presence,
          brilliance: brilliance
        },
        stereo-width: stereo-width,
        clarity-score: clarity-score,
        timestamp: u0
      }
    )
    ;; Update global stats
    (var-set total-analyses (+ (var-get total-analyses) u1))
    (ok true)
  )
)

;; Read-only functions

;; Get track analysis data
(define-read-only (get-track-analysis (track-id (string-utf8 36)) (user principal))
  (match (map-get? track-analysis-data { track-id: track-id, user: user })
    data data
    {
      frequency-balance: {
        sub-bass: u0,
        bass: u0,
        low-mid: u0,
        mid: u0,
        high-mid: u0,
        presence: u0,
        brilliance: u0
      },
      dynamic-range: u0,
      stereo-width: u0,
      timestamp: u0
    }
  )
)

;; Get phase issues data - simplified version
(define-read-only (get-phase-issues-severity (track-id-1 (string-utf8 36)) (track-id-2 (string-utf8 36)))
  (let
    (
      (track-pair-id (unwrap-panic (as-max-len? (concat track-id-1 track-id-2) u73)))
    )
    (match (map-get? phase-issues { track-pair-id: track-pair-id })
      issue (get severity issue)
      u0
    )
  )
)

;; Get masking issues data - simplified version
(define-read-only (get-masking-issues-severity (track-id-1 (string-utf8 36)) (track-id-2 (string-utf8 36)))
  (let
    (
      (track-pair-id (unwrap-panic (as-max-len? (concat track-id-1 track-id-2) u73)))
    )
    (match (map-get? masking-issues { track-pair-id: track-pair-id })
      issue (get severity issue)
      u0
    )
  )
)

;; Get mix analysis data
(define-read-only (get-mix-analysis (mix-id (string-utf8 36)) (user principal))
  (match (map-get? mix-analysis { mix-id: mix-id, user: user })
    data data
    {
      loudness-lufs: 0,
      dynamic-range: u0,
      spectral-balance: {
        sub-bass: u0,
        bass: u0,
        low-mid: u0,
        mid: u0,
        high-mid: u0,
        presence: u0,
        brilliance: u0
      },
      stereo-width: u0,
      clarity-score: u0,
      timestamp: u0
    }
  )
)

;; Check if a frequency is within a specific range
(define-read-only (is-frequency-in-range (frequency uint) (min-freq uint) (max-freq uint))
  (and (>= frequency min-freq) (<= frequency max-freq))
)

;; Identify which frequency band a specific frequency belongs to
(define-read-only (get-frequency-band (frequency uint))
  (if (is-frequency-in-range frequency SUB-BASS-MIN SUB-BASS-MAX)
    "sub-bass"
    (if (is-frequency-in-range frequency BASS-MIN BASS-MAX)
      "bass"
      (if (is-frequency-in-range frequency LOW-MID-MIN LOW-MID-MAX)
        "low-mid"
        (if (is-frequency-in-range frequency MID-MIN MID-MAX)
          "mid"
          (if (is-frequency-in-range frequency HIGH-MID-MIN HIGH-MID-MAX)
            "high-mid"
            (if (is-frequency-in-range frequency PRESENCE-MIN PRESENCE-MAX)
              "presence"
              (if (is-frequency-in-range frequency BRILLIANCE-MIN BRILLIANCE-MAX)
                "brilliance"
                "unknown"
              )
            )
          )
        )
      )
    )
  )
)

;; Get user permissions
(define-read-only (get-user-permissions (user principal))
  (match (map-get? user-permissions { user: user })
    perms perms
    { can-analyze: false, analyze-count: u0, max-tracks: u0 }
  )
)

;; Get global statistics
(define-read-only (get-global-stats)
  {
    total-analyses: (var-get total-analyses),
    total-tracks: (var-get total-tracks)
  }
)
