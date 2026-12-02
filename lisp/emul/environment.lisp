;;;; -*- coding: utf-8 -*-
;;;; Environment of the 2013 machine, adapted to this one.
;;;;
;;;; Gerland2013-4.lsp writes its session log to "/Documents/PAJ/animots-session", a folder at
;;;; the root of the disk of the 2013 machine. That folder cannot be created on a current macOS
;;;; (the root is read-only), so open-play-session would fail. open-log-session is redefined
;;;; here with the same log, in *session-directory* (out/ of the project, ignored by git). It
;;;; appends to the file instead of creating a new version (:new-version has no meaning on the
;;;; file systems of macOS): each session starts with its own headers (NUM 0, date). The log
;;;; itself, written by print-to-log-session, is unchanged.
;;;;
;;;; The player window of 2013 (2-Player-Window.lisp) shows the position of the player through a
;;;; timer, update-pos, which writes four text fields directly. LispWorks runs a timer in whatever
;;;; process is current when it expires (User Guide, 19.9.1), and a CAPI pane must only be touched
;;;; in its own process (CAPI User Guide, 4.1). On a current macOS, AppKit deadlocks: the main
;;;; thread lays out a text field while the timer thread sets its string, each waiting for the
;;;; other's lock (spinning cursor, all windows frozen; seen with LispWorks 8.1 on macOS 26).
;;;; Gerland itself already goes through apply-in-pane-process for its own fields (update-dur,
;;;; print-all-duration). start-timer is redefined here so that the timer queues update-pos in
;;;; the process of the window, as LispWorks recommends; update-pos is unchanged.
;;;;
;;;; This file also gives the size of the heap, for the trial journal (lisp/essai-session.lisp),
;;;; in LispWorks (64-bit) and in SBCL.

(in-package :animots)

(defvar *session-directory*
  ;; out/ of the project, found through the loader: when this file is loaded compiled,
  ;; *load-truename* is the compiled file, under out/fasl/.
  (let ((loader (find-package :animots-chargeur)))
    (if loader
        (merge-pathnames "out/" (symbol-value (find-symbol "*RACINE-PROJET*" loader)))
        (merge-pathnames (make-pathname :directory '(:relative :up :up "out"))
                         (make-pathname :name nil :type nil :version nil
                                        :defaults (or *load-truename* *default-pathname-defaults*)))))
  "Folder of Gerland's session log (animots-session), in place of /Documents/PAJ/.")

(defun session-log-path ()
  "Path of Gerland's session log."
  (merge-pathnames "animots-session" (truename (ensure-directories-exist *session-directory*))))

(defun open-log-session ()
  "Gerland2013-4.lsp, adapted: opens the session log in *session-directory*, appending."
  (setq *log-session-output*
        (open (session-log-path) :direction :output :if-exists :append
                                 :if-does-not-exist :create)))

(defun heap-bytes ()
  "Bytes allocated in the Lisp heap, garbage not yet collected included."
  #+lispworks (system:count-gen-num-allocation 7 t)
  #+sbcl (sb-kernel:dynamic-usage)
  #-(or lispworks sbcl) 0)

(defun old-generation-bytes ()
  "LispWorks: bytes allocated in generation 2, where a leak shows first (LispWorks User Guide,
11.5.3.2). NIL elsewhere."
  #+lispworks (system:count-gen-num-allocation 2)
  #-lispworks nil)

(defun start-timer ()
  "2-Player-Window.lisp, adapted: the timer runs update-pos in the process of the player window
(capi:execute-with-interface-if-alive), not in whatever process is current when it expires."
  (stop-timer)
  (setq *player-timer* (mp:make-timer 'capi:execute-with-interface-if-alive
                                      *player-window* 'update-pos *player-window*))
  (mp:schedule-timer-relative *player-timer* 0.1 0.5))
