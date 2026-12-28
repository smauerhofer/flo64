@block title="squares" type=app
; the squares: an app of Scheme, loaded once
(if (not (defined? 'squares)) (load 1902))
(display (squares 5))
@shadow
(squares n) the squares of n .. 1
@block title="squares: code" type=part
(define (squares n)
  (if (= n 0) '() (cons (square n) (squares (- n 1)))))
; a string over two lines
(define text "one
two")
@block title="squares: more" type=part
(define last-one (vector 'a "b"))
