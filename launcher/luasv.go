package main

// A reader for the SavedVariables files WoW writes (WTF\Account\<account>\SavedVariables\*.lua):
// plain assignments of Lua tables, numbers, strings, booleans and nil, e.g.
//
//	TopRamenProcsDB = {
//		["sessions"] = {
//			{ ["start"] = 1796260375, ... }, -- [1]
//		},
//	}
//
// Tables come back as map[any]any; keys are string, float64 or bool. Only this data subset is understood.

import (
	"fmt"
	"strconv"
	"strings"
)

type luaParser struct {
	s   string
	pos int
}

// parseSavedVariables returns each top-level assignment: name -> value.
func parseSavedVariables(src string) (map[string]any, error) {
	p := &luaParser{s: src}
	out := map[string]any{}
	for {
		p.skip()
		if p.pos >= len(p.s) {
			return out, nil
		}
		name := p.ident()
		if name == "" {
			return out, fmt.Errorf("expected a name at %d", p.pos)
		}
		p.skip()
		if !p.eat('=') {
			return out, fmt.Errorf("expected = after %s", name)
		}
		v, err := p.value()
		if err != nil {
			return out, err
		}
		out[name] = v
	}
}

func (p *luaParser) skip() {
	for p.pos < len(p.s) {
		c := p.s[p.pos]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ';' {
			p.pos++
		} else if strings.HasPrefix(p.s[p.pos:], "--") {
			if strings.HasPrefix(p.s[p.pos:], "--[[") {
				if e := strings.Index(p.s[p.pos:], "]]"); e >= 0 {
					p.pos += e + 2
					continue
				}
			}
			for p.pos < len(p.s) && p.s[p.pos] != '\n' {
				p.pos++
			}
		} else {
			return
		}
	}
}

func (p *luaParser) eat(c byte) bool {
	if p.pos < len(p.s) && p.s[p.pos] == c {
		p.pos++
		return true
	}
	return false
}

func (p *luaParser) ident() string {
	start := p.pos
	for p.pos < len(p.s) {
		c := p.s[p.pos]
		if c == '_' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || (p.pos > start && c >= '0' && c <= '9') {
			p.pos++
		} else {
			break
		}
	}
	return p.s[start:p.pos]
}

func (p *luaParser) value() (any, error) {
	p.skip()
	if p.pos >= len(p.s) {
		return nil, fmt.Errorf("unexpected end")
	}
	c := p.s[p.pos]
	switch {
	case c == '{':
		return p.table()
	case c == '"' || c == '\'':
		return p.str()
	case c == '-' || c == '.' || c >= '0' && c <= '9':
		return p.number()
	}
	w := p.ident()
	switch w {
	case "true":
		return true, nil
	case "false":
		return false, nil
	case "nil":
		return nil, nil
	}
	return nil, fmt.Errorf("unexpected %q at %d", w, p.pos)
}

func (p *luaParser) number() (any, error) {
	start := p.pos
	for p.pos < len(p.s) && strings.IndexByte("+-0123456789.eExXabcdefABCDEF", p.s[p.pos]) >= 0 {
		p.pos++
	}
	t := p.s[start:p.pos]
	if strings.HasPrefix(t, "0x") || strings.HasPrefix(t, "-0x") {
		n, err := strconv.ParseInt(strings.Replace(t, "0x", "", 1), 16, 64)
		return float64(n), err
	}
	f, err := strconv.ParseFloat(t, 64)
	if err != nil {
		return nil, fmt.Errorf("bad number %q", t)
	}
	return f, nil
}

func (p *luaParser) str() (any, error) {
	q := p.s[p.pos]
	p.pos++
	var b strings.Builder
	for p.pos < len(p.s) {
		c := p.s[p.pos]
		p.pos++
		if c == q {
			return b.String(), nil
		}
		if c == '\\' && p.pos < len(p.s) {
			e := p.s[p.pos]
			p.pos++
			switch e {
			case 'n':
				b.WriteByte('\n')
			case 't':
				b.WriteByte('\t')
			case 'r':
				b.WriteByte('\r')
			case '\n':
				b.WriteByte('\n')
			default:
				if e >= '0' && e <= '9' { // \ddd
					n := int(e - '0')
					for k := 0; k < 2 && p.pos < len(p.s) && p.s[p.pos] >= '0' && p.s[p.pos] <= '9'; k++ {
						n = n*10 + int(p.s[p.pos]-'0')
						p.pos++
					}
					b.WriteByte(byte(n))
				} else {
					b.WriteByte(e)
				}
			}
			continue
		}
		b.WriteByte(c)
	}
	return nil, fmt.Errorf("unterminated string")
}

func (p *luaParser) table() (any, error) {
	p.pos++ // {
	t := map[any]any{}
	n := 1
	for {
		p.skip()
		if p.eat('}') {
			return t, nil
		}
		var key any
		if p.eat('[') {
			k, err := p.value()
			if err != nil {
				return nil, err
			}
			p.skip()
			if !p.eat(']') {
				return nil, fmt.Errorf("expected ] at %d", p.pos)
			}
			p.skip()
			if !p.eat('=') {
				return nil, fmt.Errorf("expected = at %d", p.pos)
			}
			key = k
		} else {
			// name = value, or a list item
			save := p.pos
			id := p.ident()
			p.skip()
			if id != "" && id != "true" && id != "false" && id != "nil" && p.eat('=') {
				key = id
			} else {
				p.pos = save
				key = float64(n)
				n++
			}
		}
		v, err := p.value()
		if err != nil {
			return nil, err
		}
		if v != nil {
			t[key] = v
		}
		p.skip()
		if !p.eat(',') && !p.eat(';') {
			p.skip()
			if p.eat('}') {
				return t, nil
			}
			return nil, fmt.Errorf("expected , or } at %d", p.pos)
		}
	}
}

// small helpers for reading parsed tables
func tbl(v any) map[any]any { m, _ := v.(map[any]any); return m }
func num(v any) float64     { f, _ := v.(float64); return f }
func str(v any) string      { s, _ := v.(string); return s }
func get(m map[any]any, k string) any {
	if m == nil {
		return nil
	}
	return m[k]
}

// list returns a table's 1, 2, 3... entries in order.
func list(v any) []any {
	m := tbl(v)
	var out []any
	for i := 1; ; i++ {
		x, ok := m[float64(i)]
		if !ok {
			return out
		}
		out = append(out, x)
	}
}
