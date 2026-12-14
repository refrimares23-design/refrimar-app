package main

import (
	"testing"
	"time"
)

// La secuencia continúa entre conexiones y nunca repite el número anterior (ni al dar la vuelta).
func TestSecuenciaPNPNoSeRepite(t *testing.T) {
	secPNP = 0
	previo := siguienteSecPNP()
	if previo < 0x20 || previo >= 0x7F {
		t.Fatalf("primera secuencia fuera de rango: %#x", previo)
	}
	for i := 0; i < 1000; i++ {
		s := siguienteSecPNP()
		if s == previo {
			t.Fatalf("la secuencia %#x se repitió seguida (vuelta %d)", s, i)
		}
		if s < 0x20 || s > 0x7F {
			t.Fatalf("secuencia fuera de rango: %#x", s)
		}
		previo = s
	}
}

type falsaOcupada struct{ n, ocupadas int }

func (f *falsaOcupada) enviar(cmd string, espera time.Duration) (bool, []string, []byte) {
	f.n++
	est := "4a"
	if f.n <= f.ocupadas {
		est = "45"
	}
	return true, []string{"0080", "0600", "20", "00", est}, []byte("x")
}
func (f *falsaOcupada) nombre() string { return "falsa" }
func (f *falsaOcupada) cerrar()        {}

// Con la impresora ocupada (estado 45) se espera hasta que quede lista (4a); si ya está lista no espera.
func TestEsperarListaPNP(t *testing.T) {
	f := &falsaOcupada{ocupadas: 2}
	esperarListaPNP(f, 30*time.Second)
	if f.n != 3 {
		t.Fatalf("debía consultar 3 veces (2 ocupada + 1 lista), consultó %d", f.n)
	}
	g := &falsaOcupada{}
	esperarListaPNP(g, 30*time.Second)
	if g.n != 1 {
		t.Fatalf("lista: debía consultar 1 vez, consultó %d", g.n)
	}
}
