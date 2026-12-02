;;;; -*- coding: utf-8 -*-
;;;; CoreMIDI output driver of the emulated MidiShare.
;;;;
;;;; What MidiShare (number 0) receives is turned into MIDI bytes by driver-output
;;;; (midishare.lisp), then handed to the function *output*. coremidi-open sets *output* to
;;;; coremidi-output, which sends each message to CoreMIDI, on the endpoint of its port:
;;;;  - by default, a virtual source per port, "Animots A" for port 0 and "Animots B" for port
;;;;    1, the names of the JavaScript port: Kontakt's configuration stays valid (the two
;;;;    versions must not run at the same time);
;;;;  - or, for a port given a target, the existing destination whose name contains it (an IAC
;;;;    bus, as for the deployed installation), through an output port (MIDISend).
;;;; A message for a port without an endpoint is dropped.
;;;;
;;;; Timestamps. Each packet carries the host time (mach_absolute_time) of its MidiShare date,
;;;; plus *coremidi-advance* milliseconds. With an advance of 0, a message goes out when the
;;;; clock reaches its date, timestamped "now". With a positive advance, the whole output is
;;;; delayed by that much, and a clock late by less than the advance (garbage collection) no
;;;; longer shows, provided the receiver honours future timestamps: CoreMIDI schedules them
;;;; for a destination (MIDISend), and passes them to the receiver for a virtual source
;;;; (MIDIReceived).
;;;;
;;;; The C calls go through define-c, which expands into the FLI of LispWorks or into sb-alien
;;;; for SBCL: the same driver runs in both, and SBCL tests it for real (lisp/sbcl-coremidi.lisp).
;;;; Messages use MIDIPacketList, deprecated since macOS 11 in favour of MIDIEventList but still
;;;; available. On a system without CoreMIDI, the file loads and coremidi-open signals an error.

(in-package :midishare)

;;; ------------------------------------------------------------------ foreign interface

(eval-when (:compile-toplevel :load-toplevel :execute)
  ;; One table per Lisp, behind a reader conditional: the reader of LispWorks must never meet a
  ;; symbol of SB-ALIEN, a package it does not have.
  (defparameter *c-types*
    #+lispworks
    ;; (:pointer :void) accepts any FLI pointer as an argument (FLI manual, :void)
    '((:void . :void) (:ptr . (:pointer :void)) (:u8 . :uint8) (:s32 . :int32) (:u32 . :uint32)
      (:long . :int64) (:ulong . :uint64) (:u64 . :uint64))
    #+sbcl
    '((:void . sb-alien:void)
      (:ptr . sb-sys:system-area-pointer)
      (:u8 . (sb-alien:unsigned 8))
      (:s32 . (sb-alien:signed 32))
      (:u32 . (sb-alien:unsigned 32))
      (:long . (sb-alien:signed 64))         ; long, CFIndex (64-bit macOS)
      (:ulong . (sb-alien:unsigned 64))      ; unsigned long, ItemCount, ByteCount
      (:u64 . (sb-alien:unsigned 64)))       ; MIDITimeStamp
    #-(or lispworks sbcl) '()
    "C types used by the driver: (type . spelling in the Lisp at hand).")

  (defun c-type (type)
    "Spelling of the C TYPE for the Lisp at hand."
    (let ((entry (assoc type *c-types*)))
      (unless entry (error "define-c: unknown C type ~S" type))
      (cdr entry))))

(defmacro define-c (name c-name module result &rest args)
  "Defines NAME as a call to the C function C-NAME of MODULE (a name registered by
register-frameworks), returning RESULT, with ARGS a list of (name type)."
  #+lispworks
  `(fli:define-foreign-function (,name ,c-name :source)
       ,(mapcar (lambda (a) (list (first a) (c-type (second a)))) args)
     :result-type ,(c-type result)
     :module ,module)
  #+sbcl
  (progn
    module
    `(sb-alien:define-alien-routine (,c-name ,name) ,(c-type result)
       ,@(mapcar (lambda (a) (list (first a) (c-type (second a)))) args)))
  #-(or lispworks sbcl)
  `(defun ,name (&rest args)
     (declare (ignore args))
     (error "CoreMIDI: no foreign interface for this Lisp (~A)." ,c-name)))

(defparameter *frameworks*
  '(("CoreMIDI" "/System/Library/Frameworks/CoreMIDI.framework/CoreMIDI")
    ("CoreFoundation" "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    ("libSystem" "/usr/lib/libSystem.B.dylib"))
  "Libraries of the driver: (module path).")

(defun coremidi-available-p ()
  "True if this system has CoreMIDI. Since macOS 11 the binaries of the system libraries are
only in the dyld shared cache: CoreMIDI.framework/CoreMIDI is a dangling link (probe-file gives
NIL in LispWorks), but dlopen still finds it. The folder of the framework is tested instead."
  (and (probe-file "/System/Library/Frameworks/CoreMIDI.framework/") t))

(defvar *frameworks-registered* nil "True once register-frameworks has run.")

(defun register-frameworks ()
  "Makes the libraries of the driver known to the Lisp (nothing to do without CoreMIDI)."
  (when (coremidi-available-p)
    (loop for (module path) in *frameworks*
          do #+lispworks (fli:register-module module :real-name path)
             #+sbcl (progn module (sb-alien:load-shared-object path :dont-save t)))
    (setf *frameworks-registered* t)))

(register-frameworks)

;;; Raw memory: buffers allocated once, read and written byte by byte or by 32-bit words.

(defun foreign-buffer (bytes)
  "A foreign buffer of BYTES bytes, never freed (the driver allocates a handful)."
  #+lispworks (fli:allocate-foreign-object :type :uint8 :nelems bytes)
  #+sbcl (sb-alien:alien-sap (sb-alien:make-alien (sb-alien:unsigned 8) bytes))
  #-(or lispworks sbcl) (error "CoreMIDI: no foreign interface for this Lisp (~D bytes)." bytes))

(defun buffer-u8 (buffer offset)
  "Byte at OFFSET of BUFFER."
  #+lispworks (fli:dereference buffer :index offset)
  #+sbcl (sb-sys:sap-ref-8 buffer offset))

(defun (setf buffer-u8) (value buffer offset)
  #+lispworks (setf (fli:dereference buffer :index offset) value)
  #+sbcl (setf (sb-sys:sap-ref-8 buffer offset) value))

(defun buffer-u32 (buffer offset)
  "Unsigned 32-bit word at OFFSET of BUFFER, in the byte order of the machine."
  #+lispworks (fli:dereference (fli:make-pointer :address (+ (fli:pointer-address buffer) offset)
                                                 :type :uint32))
  #+sbcl (sb-sys:sap-ref-32 buffer offset))

(defun buffer-pointer (buffer offset)
  "Pointer stored at OFFSET of BUFFER."
  #+lispworks (fli:dereference (fli:make-pointer :address (+ (fli:pointer-address buffer) offset)
                                                 :type '(:pointer :void)))
  #+sbcl (sb-sys:sap-ref-sap buffer offset))

(defun null-pointer ()
  "The null pointer."
  #+lispworks fli:*null-pointer*
  #+sbcl (sb-sys:int-sap 0))

(defun null-pointer-p (p)
  "True if P is the null pointer."
  #+lispworks (fli:null-pointer-p p)
  #+sbcl (zerop (sb-sys:sap-int p)))

;;; C functions (CoreMIDI/MIDIServices.h, CoreFoundation/CFString.h, mach/mach_time.h).

(define-c %cfstring-create "CFStringCreateWithCString" "CoreFoundation" :ptr
  (allocator :ptr) (cstring :ptr) (encoding :u32))
(define-c %cfstring-get-cstring "CFStringGetCString" "CoreFoundation" :u8
  (string :ptr) (buffer :ptr) (size :long) (encoding :u32))
(define-c %cfrelease "CFRelease" "CoreFoundation" :void (object :ptr))

(define-c %midi-client-create "MIDIClientCreate" "CoreMIDI" :s32
  (name :ptr) (notify :ptr) (refcon :ptr) (out-client :ptr))
(define-c %midi-client-dispose "MIDIClientDispose" "CoreMIDI" :s32 (client :u32))
(define-c %midi-source-create "MIDISourceCreate" "CoreMIDI" :s32
  (client :u32) (name :ptr) (out-source :ptr))
(define-c %midi-endpoint-dispose "MIDIEndpointDispose" "CoreMIDI" :s32 (endpoint :u32))
(define-c %midi-output-port-create "MIDIOutputPortCreate" "CoreMIDI" :s32
  (client :u32) (name :ptr) (out-port :ptr))
(define-c %midi-number-of-destinations "MIDIGetNumberOfDestinations" "CoreMIDI" :ulong)
(define-c %midi-get-destination "MIDIGetDestination" "CoreMIDI" :u32 (index :ulong))
(define-c %midi-object-get-string-property "MIDIObjectGetStringProperty" "CoreMIDI" :s32
  (object :u32) (property :ptr) (out-string :ptr))
(define-c %midi-packet-list-init "MIDIPacketListInit" "CoreMIDI" :ptr (packet-list :ptr))
(define-c %midi-packet-list-add "MIDIPacketListAdd" "CoreMIDI" :ptr
  (packet-list :ptr) (list-size :ulong) (current :ptr) (time :u64) (n-data :ulong) (data :ptr))
(define-c %midi-received "MIDIReceived" "CoreMIDI" :s32 (source :u32) (packet-list :ptr))
(define-c %midi-send "MIDISend" "CoreMIDI" :s32 (port :u32) (destination :u32) (packet-list :ptr))

(define-c %mach-absolute-time "mach_absolute_time" "libSystem" :u64)
(define-c %mach-timebase-info "mach_timebase_info" "libSystem" :s32 (info :ptr))

;;; ------------------------------------------------------------------ strings

(defconstant +utf8+ #x08000100 "kCFStringEncodingUTF8.")

(defun utf8-encode (string)
  "The UTF-8 bytes of STRING, as a list."
  (loop for ch across string
        for c = (char-code ch)
        append (cond ((< c #x80) (list c))
                     ((< c #x800) (list (logior #xC0 (ash c -6)) (logior #x80 (logand c #x3F))))
                     ((< c #x10000) (list (logior #xE0 (ash c -12))
                                          (logior #x80 (logand (ash c -6) #x3F))
                                          (logior #x80 (logand c #x3F))))
                     (t (list (logior #xF0 (ash c -18))
                              (logior #x80 (logand (ash c -12) #x3F))
                              (logior #x80 (logand (ash c -6) #x3F))
                              (logior #x80 (logand c #x3F)))))))

(defun utf8-decode (bytes)
  "The string of the UTF-8 BYTES (a list)."
  (with-output-to-string (s)
    (loop while bytes
          do (let* ((b (pop bytes))
                    (n (cond ((< b #x80) 0) ((< b #xE0) 1) ((< b #xF0) 2) (t 3)))
                    (c (if (zerop n) b (logand b (ash #x3F (- n))))))
               (dotimes (i n) (setf c (logior (ash c 6) (logand (or (pop bytes) 0) #x3F))))
               (write-char (code-char c) s)))))

(defvar *string-buffer* nil "Foreign buffer for C strings (names), 1024 bytes.")

(defun make-cfstring (string)
  "A new CFString for STRING, to release with %cfrelease."
  (let ((bytes (utf8-encode string)))
    (when (>= (length bytes) 1024) (error "CoreMIDI: name too long: ~A" string))
    (loop for b in bytes for i from 0 do (setf (buffer-u8 *string-buffer* i) b))
    (setf (buffer-u8 *string-buffer* (length bytes)) 0)
    (let ((cf (%cfstring-create (null-pointer) *string-buffer* +utf8+)))
      (when (null-pointer-p cf) (error "CoreMIDI: CFStringCreateWithCString failed for ~S" string))
      cf)))

(defun cfstring-string (cf)
  "The Lisp string of the CFString CF."
  (if (zerop (%cfstring-get-cstring cf *string-buffer* 1024 +utf8+))
      ""
      (utf8-decode (loop for i from 0 for b = (buffer-u8 *string-buffer* i)
                         until (zerop b) collect b))))

(defmacro with-cfstring ((var string) &body body)
  "Runs BODY with VAR bound to a CFString of STRING, released afterwards."
  `(let ((,var (make-cfstring ,string)))
     (unwind-protect (progn ,@body) (%cfrelease ,var))))

;;; ------------------------------------------------------------------ driver state

(defvar *coremidi-advance* 0
  "Milliseconds added to the timestamp of every message (see the head of the file).")

(defstruct (endpoint (:constructor make-endpoint (kind ref name)))
  "Where a MidiShare port goes: a virtual source (:source, MIDIReceived) or an existing
destination (:destination, MIDISend through the output port)."
  kind ref name)

(defvar *client* nil "MIDIClientRef of the driver, while open.")
(defvar *output-port* nil "MIDIPortRef of the output port, if a destination is used.")
(defvar *endpoints* (vector) "Endpoint of each MidiShare port (index), or NIL.")
(defvar *out-buffer* nil "Foreign buffer receiving the out parameters of CoreMIDI, 16 bytes.")
(defvar *data-buffer* nil "Foreign buffer of the bytes of a message.")
(defvar *packet-list* nil "Foreign buffer of the MIDIPacketList sent.")
(defconstant +data-size+ 1024 "Largest message sent, in bytes.")
(defconstant +packet-list-size+ 2048 "Size of the MIDIPacketList buffer, in bytes.")
(defvar *host-units-per-ms* 1000000 "mach_absolute_time units per millisecond.")
(defvar *coremidi-sent* 0 "Messages sent since coremidi-open.")

(defun check-status (status what)
  "Signals an error if the OSStatus STATUS of WHAT is not noErr."
  (unless (zerop status)
    (error "CoreMIDI : ~A a échoué (OSStatus ~D)." what status)))

(defun ensure-buffers ()
  "Allocates the foreign buffers and reads the timebase, once."
  (unless *packet-list*
    (setf *string-buffer* (foreign-buffer 1024)
          *out-buffer* (foreign-buffer 16)
          *data-buffer* (foreign-buffer +data-size+)
          *packet-list* (foreign-buffer +packet-list-size+))
    ;; mach_timebase_info: numer / denom nanoseconds per unit (125/3 on Apple Silicon)
    (check-status (%mach-timebase-info *out-buffer*) "mach_timebase_info")
    (let ((numer (buffer-u32 *out-buffer* 0)) (denom (buffer-u32 *out-buffer* 4)))
      (setf *host-units-per-ms* (/ (* 1000000 denom) numer)))))

;;; ------------------------------------------------------------------ time

(defun precise-time-ms ()
  "Current date of the real clock, in milliseconds, with its fraction (a rational)."
  (/ (* (- (get-internal-real-time) *origin*) 1000) internal-time-units-per-second))

(defun date->host-time (date)
  "Host time (mach_absolute_time units) at which the real clock reaches DATE (ms)."
  (let ((now-host (%mach-absolute-time))
        (now-ms (precise-time-ms)))
    (max 0 (round (+ now-host (* (- date now-ms) *host-units-per-ms*))))))

(defun host-time->ns (host-time)
  "HOST-TIME in nanoseconds (the unit of process.hrtime in Node, on macOS)."
  (round (* host-time 1000000) *host-units-per-ms*))

(defun packet-time (date)
  "Timestamp of a message of date DATE: 0 (now) with no advance or with the simulated clock,
else the host time of DATE + *coremidi-advance*."
  (if (or (eq *clock* :simulated) (<= *coremidi-advance* 0))
      0
      (date->host-time (+ date *coremidi-advance*))))

;;; ------------------------------------------------------------------ output

(defun coremidi-output (date port bytes)
  "Driver function for *output*: sends the message BYTES (a vector) of DATE to the endpoint of
PORT, if it has one."
  (let ((endpoint (and (< -1 port (length *endpoints*)) (aref *endpoints* port)))
        (n (length bytes)))
    (when endpoint
      (when (> n +data-size+) (error "CoreMIDI : message de ~D octets, trop long." n))
      (dotimes (i n) (setf (buffer-u8 *data-buffer* i) (aref bytes i)))
      (let* ((first (%midi-packet-list-init *packet-list*))
             (packet (%midi-packet-list-add *packet-list* +packet-list-size+ first
                                            (packet-time date) n *data-buffer*)))
        (when (null-pointer-p packet) (error "CoreMIDI : MIDIPacketListAdd a échoué (~D octets)." n))
        (check-status (if (eq (endpoint-kind endpoint) :source)
                          (%midi-received (endpoint-ref endpoint) *packet-list*)
                          (%midi-send *output-port* (endpoint-ref endpoint) *packet-list*))
                      (if (eq (endpoint-kind endpoint) :source) "MIDIReceived" "MIDISend"))
        (incf *coremidi-sent*)))))

(defun out-u32 ()
  "The 32-bit out parameter just written by CoreMIDI."
  (buffer-u32 *out-buffer* 0))

(defun coremidi-destinations ()
  "Names of the existing MIDI destinations, in CoreMIDI order."
  (ensure-buffers)
  (with-cfstring (property "displayName")       ; kMIDIPropertyDisplayName
    (loop for i from 0 below (%midi-number-of-destinations)
          collect (let ((dest (%midi-get-destination i)))
                    (if (zerop (%midi-object-get-string-property dest property *out-buffer*))
                        (let ((cf (buffer-pointer *out-buffer* 0)))
                          (prog1 (cfstring-string cf) (%cfrelease cf)))
                        "")))))

(defun find-destination (target)
  "The destination whose name contains TARGET (case ignored): (ref name), or an error that
lists the destinations."
  (let* ((names (coremidi-destinations))
         (i (position-if (lambda (n) (search target n :test #'char-equal)) names)))
    (unless i
      (error "CoreMIDI : destination « ~A » introuvable. Disponibles : ~:[aucune~;~:*~{~A~^, ~}~]."
             target names))
    (list (%midi-get-destination i) (nth i names))))

(defun coremidi-close ()
  "Closes the driver: removes the virtual sources and the client; *output* goes back to NIL if
it was the driver."
  (with-lock-held
    (when (eq *output* #'coremidi-output) (setf *output* nil))
    (loop for e across *endpoints*
          when (and e (eq (endpoint-kind e) :source))
            do (%midi-endpoint-dispose (endpoint-ref e)))
    (when *client* (%midi-client-dispose *client*))
    (setf *client* nil *output-port* nil *endpoints* (vector)))
  (values))

(defun coremidi-open (&key (names '("Animots A" "Animots B")) (targets '()) (advance 0)
                           (client-name "Animots"))
  "Opens the CoreMIDI driver and makes it the output of MidiShare. Port i goes to the existing
destination whose name contains the i-th element of TARGETS, when it is a string, else to a new
virtual source named by the i-th element of NAMES. ADVANCE (ms) sets *coremidi-advance*.
Returns the names of the endpoints, port by port."
  (unless (coremidi-available-p) (error "CoreMIDI absent de ce système."))
  (unless *frameworks-registered* (register-frameworks))
  (coremidi-close)
  (ensure-buffers)
  (with-lock-held
    (with-cfstring (name client-name)
      (check-status (%midi-client-create name (null-pointer) (null-pointer) *out-buffer*)
                    "MIDIClientCreate")
      (setf *client* (out-u32)))
    (let ((endpoints '()))
      (loop for port from 0 below (max (length names) (length targets))
            for target = (nth port targets)
            do (push (cond ((stringp target)
                            (unless *output-port*
                              (with-cfstring (name (format nil "~A sortie" client-name))
                                (check-status (%midi-output-port-create *client* name *out-buffer*)
                                              "MIDIOutputPortCreate")
                                (setf *output-port* (out-u32))))
                            (destructuring-bind (ref name) (find-destination target)
                              (make-endpoint :destination ref name)))
                           ((nth port names)
                            (with-cfstring (name (nth port names))
                              (check-status (%midi-source-create *client* name *out-buffer*)
                                            "MIDISourceCreate"))
                            (make-endpoint :source (out-u32) (nth port names)))
                           (t nil))
                     endpoints))
      (setf *endpoints* (coerce (nreverse endpoints) 'vector)
            *coremidi-advance* advance
            *coremidi-sent* 0
            *output* #'coremidi-output))
    (map 'list (lambda (e) (and e (endpoint-name e))) *endpoints*)))
