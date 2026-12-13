; Σ-Lisp demo — read at compile time with @embedFile and evaluated top to
; bottom by the interpreter. Every line below is a form the reader turns
; into cells, and the printed lines are the values it hands back.

(print "  (+ 1 2 * 3)")
(print (+ 1 (* 2 3)))

(define square (lambda (n) (* n n)))
(print (square 12))

(define fact
  (lambda (n)
    (if (< n 2)
        1
        (* n (fact (- n 1))))))
(print (fact 10))

(define fib
  (lambda (n)
    (if (< n 2)
        n
        (+ (fib (- n 1)) (fib (- n 2))))))
(print (fib 20))

; a higher-order function defined in Σ-Lisp itself
(define map
  (lambda (f xs)
    (if (null? xs)
        ()
        (cons (f (car xs)) (map f (cdr xs))))))
(print (map square (list 1 2 3 4 5)))

; closures capture their environment
(define make-adder (lambda (n) (lambda (x) (+ x n))))
(define add10 (make-adder 10))
(print (add10 32))

(print (list 1 2.5 "three" #t ()))
(print (/ 7 2))
(print (/ 7 2.0))
(print (and #t 1 "text"))
(print (or #f 7))
(print (not (= 3 4)))
(print (length (list "a" "b" "c")))
(print (quote (a b c)))
(print (begin (print "  (a side effect inside begin)") 99))
