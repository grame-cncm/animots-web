;;;; -*- coding: utf-8 -*-
;;;; Packages of the emulation: MIDISHARE and ANIMOTS.
;;;;
;;;; MIDISHARE replaces the package created by 1-MidiShare/0-MidiShare-CFFI.lisp. Its export
;;;; list is the original one (CFFI interface by Heinrich Taube, LLGPL), taken over as is: the
;;;; CLCE files that are kept access it through (use-package :midishare).
;;;;
;;;; ANIMOTS stands for CL-USER, where LispWorks loaded CLCE in 2013. A separate package, which
;;;; uses only COMMON-LISP, avoids name clashes with the packages specific to LispWorks or to
;;;; SBCL. Two symbols of COMMON-LISP are shadowed there:
;;;;  - REVERSE: 1-TimeGenerators.lisp declares a variable of that name SPECIAL, which SBCL
;;;;    refuses for a symbol of COMMON-LISP. The function animots::reverse remains CL's.
;;;;  - RANDOM: to be able to choose the generator (decision still open). By default,
;;;;    animots::random is the implementation's, as in 2013.

(defpackage :midishare
  (:use :common-lisp)
  (:nicknames :ms)
  (:export :typenote :typekeyon :typekeyoff :typekeypress
           :typectrlchange :typeprogchange :typechanpress :typepitchwheel
           :typepitchbend :typesongpos :typesongsel :typeclock :typestart
           :typecontinue :typestop :typetune :typeactivesens :typereset
           :typesysex :typestream :typeprivate :typeprocess :typedprocess
           :typeqframe :typectrl14b :typenonregparam :typeregparam
           :typeseqnum :typetextual :typecopyright :typeseqname
           :typeinstrname :typelyric :typemarker :typecuepoint
           :typechanprefix :typeendtrack :typetempo :typesmpteoffset
           :typetimesign :typekeysign :typespecific :typeportprefix
           :typercvalarm :typeapplalarm :typereserved :typedead
           :midierrspace :midierrrefnum :midierrbadtype :midierrindex
           :modemport :printerport :midiexternalsync :midisyncanyport
           :smpte24fr :smpte25fr :smpte29fr :smpte30fr :midiopenappl
           :midicloseappl :midichgname :midichgconnect :midiopenmodem
           :midiclosemodem :midiopenprinter :midicloseprinter
           :midisyncstart :midisyncstop :midichangesync :midiopendriver
           :midiclosedriver :midiaddslot :midiremoveslot
           :midichgslotconnect :midichgslotname :link :date :evtype :ref
           :port :chan :field :fieldslist :pitch :vel :dur :linkse
           :linkst :kpress :ctrl :param :num :prefix :tempo :seconds
           :subframes :valint :pgm :bend :clk :song :fields :text :fmsg
           :fcount :tsnum :tsdenom :tsclick :tsquarter :alteration
           :minor-scale :info :firstev :lastev :midishare :midigetversion
           :midicountappls :midigetindappl :midigetnamedappl :midiopen
           :midiclose :midigetname :midisetname :midigetinfo :midisetinfo
           :midinewfilter :midifreefilter :midiacceptchan
           :midiaccepttype :midiacceptport :midiisacceptedchan
           :midiisacceptedtype :midiisacceptedport :midigetfilter
           :midisetfilter :midigetrcvalarm :midisetrcvalarm
           :midigetapplalarm :midisetapplalarm :midiconnect
           :midiisconnected :midigetportstate :midisetportstate
           :midifreespace :midinewev :midicopyev :midifreeev :midisetfield
           :midigetfield :midiaddfield :midicountfields :midinewseq
           :midiaddseq :midifreeseq :midiclearseq :midiapplyseq
           :midigettime :midisendim :midisend :midisendat :midicountevs
           :midigetev :midiavailev :midiflushevs :midireadsync
           :midiwritesync :midicall :miditask :mididtask
           :midiforgettaskhdl :midiforgettask :midicountdtasks
           :midiflushdtasks :midiexec1dtask :midinewcell :midifreecell
           :miditotalspace :midigrowspace :midigetsyncinfo
           :midisetsyncmode :midigetexttime :midiint2exttime
           :midiext2inttime :miditime2smpte :midismpte2time
           :midicountdrivers :midigetinddriver :midigetdriverinfos
           :midigetindslot :midigetslotinfos :midiconnectslot
           :midiisslotconnected :midinewsmptelocation
           :midifreesmptelocation :midinewsyncinfo :midifreesyncinfo
           :nullptrp :nullptr :load-framework-bundle :get-fun-addr
           :midi-ev-ptr :midi-seq-ptr
           :add-startup-action :add-quit-action :midishare-framework
           ;; added api
           :midishare-receive :midishare-stop-receive
           ))

(defpackage :animots
  (:use :common-lisp)
  (:shadow #:random #:reverse))

;;; Two LispWorks functions that the 2013 code calls without a prefix, because CL-USER uses
;;; the LISPWORKS package: quit (Quit button of Gerland) and lisp-image-name (6Enigma.lisp, to
;;; locate the files of the Finale output, unused by Gerland).
;;; LispWorks: its own are imported. SBCL: equivalents.
#+lispworks
(import '(lispworks:quit lispworks:lisp-image-name) :animots)

(in-package :animots)

#+sbcl
(defun quit (&rest args)
  "SBCL equivalent of lispworks:quit: quits the image."
  (declare (ignore args))
  (sb-ext:exit))

#-lispworks
(defun lisp-image-name ()
  "SBCL equivalent of lispworks:lisp-image-name: a dummy path, as in the test bench."
  "/animots/image/Contents/MacOS/Animots")

(defun reverse (seq)
  "The Common Lisp function REVERSE, under the shadowed name (see the header)."
  (cl:reverse seq))

(defvar *random* nil
  "Replacement random generator: NIL for the implementation's, otherwise a function of (n)
that follows the contract of CL:RANDOM.")

(defun random (n &optional (state *random-state*))
  "(random n): integer in [0, n) if n is an integer, float otherwise, through *RANDOM* if it is given."
  (if *random* (funcall *random* n) (cl:random n state)))
