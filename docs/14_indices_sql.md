# Índices SQL: B-tree, Hash y GiST por dentro

Los ejemplos ejecutables están en `indices/` (`btree.sql`, `hash.sql`, `gist.sql`) y terminan en `ROLLBACK`. Todo está probado en PostgreSQL 18. Este documento explica **cómo es cada índice internamente** y **cuándo usarlo**.

---

## 1. Qué es un índice

Una tabla en PostgreSQL es un *heap*: páginas de 8 KB con filas en el orden en que se insertaron. Para encontrar `WHERE nota = 18` sin índice hay que leer todas las páginas (**Seq Scan**).

Un índice es una estructura **aparte** que guarda pares *(clave, TID)*. El TID (*tuple id*) es la dirección de la fila en el heap: (página, posición).

```mermaid
flowchart LR
    Q["WHERE nota = 18"] --> I["Índice<br/>(clave → TID)"]
    I -- "(3, 7)" --> P3["heap pág. 3<br/>fila 7"]
    I -- "(9, 2)" --> P9["heap pág. 9<br/>fila 2"]
    Q -. "sin índice" .-> ALL["leer TODAS<br/>las páginas"]
```

Cómo puede usar el índice el planificador (son los nombres que aparecen en `EXPLAIN`):

| Plan | Qué hace | Cuándo lo elige |
|---|---|---|
| `Index Scan` | Recorre el índice y va al heap por cada TID | Pocas filas, o cuando necesita el orden del índice |
| `Index Only Scan` | Responde solo con el índice, sin ir al heap | Todas las columnas pedidas están en el índice |
| `Bitmap Index Scan` + `Bitmap Heap Scan` | Junta los TIDs en un mapa de bits, los ordena por página y lee cada página una vez | Cantidad media de filas |
| `Seq Scan` | Ignora el índice | Muchas filas, o una condición que el índice no soporta |

Un índice **no es gratis**: cada `INSERT`, `UPDATE` o `DELETE` también lo modifica, ocupa disco y memoria caché, y el planificador puede no usarlo nunca. Se crea para consultas concretas y se verifica con `EXPLAIN`.

---

## 2. B-tree

### 2.1 Cómo es por dentro

PostgreSQL implementa un **B+tree** (variante de Lehman y Yao). Para la teoría general, inserción y borrado, ver `docs/09_btree.md`.

- **Cada nodo es una página de 8 KB.** Con claves `int` caben unas 300-400 por página (*fan-out*), no 2 como en el AVL del proyecto.
- **Solo las hojas tienen los TIDs.** Los nodos internos guardan claves separadoras para decidir hacia qué hijo bajar.
- **Las hojas están enlazadas** en ambos sentidos y en orden, así que un rango baja una vez y luego avanza por la lista.
- **Siempre balanceado:** todas las hojas están a la misma profundidad.
- Cada página tiene un **high key** (cota superior) y un enlace a su hermana derecha. Esto permite que un lector siga buscando mientras otro proceso divide la página, sin bloquear todo el árbol.

```
                            ┌─────────────────────────┐
  raíz (nivel 2)            │   500   │   1000        │
                            └──┬──────────┬────────┬──┘
                ┌──────────────┘          │        └──────────────┐
         ┌──────▼──────┐          ┌───────▼─────┐          ┌──────▼──────┐
 internos│ 100 200 ... │          │ 600 700 ... │          │ 1100 ...    │
         └──┬───┬──────┘          └──┬──────────┘          └──┬──────────┘
            ▼   ▼                    ▼                        ▼
 hojas  [1..99]⇄[100..199]⇄ ... ⇄[500..599]⇄ ... ⇄[1000..1099]⇄ ...
         │ │ │
         ▼ ▼ ▼   TIDs → heap
```

**Por qué es tan bajo.** Con fan-out f, la altura es ⌈log_f(n)⌉:

| Filas | Altura con f ≈ 300 | Lecturas de página para encontrar una clave |
|---|---|---|
| 300 | 1 | 1 |
| 90 000 | 2 | 2 |
| 27 000 000 | 3 | 3 |
| 8 100 000 000 | 4 | 4 |

Un AVL con 27 millones de claves tendría unos 25 niveles, es decir 25 accesos a disco. El B-tree lo hace en 3, y la raíz y los primeros niveles casi siempre están en caché.

### 2.2 Operaciones

```mermaid
flowchart TD
    A["Buscar 18"] --> R["raíz: 18 < 500 → hijo 0"]
    R --> I["interno: 18 < 100 → hijo 0"]
    I --> H["hoja [1..99]: búsqueda binaria → 18"]
    H --> T["TIDs de las filas con nota 18"]
    H -. "BETWEEN 18 AND 20:<br/>sigue por la hoja → 19, 20" .-> H2["siguiente hoja si hace falta"]
```

- **Insertar:** baja hasta la hoja y, si hay espacio, inserta en orden. Si la hoja está llena, se **divide** en dos, sube la clave separadora al padre y, si el padre también se llena, se divide a su vez. Solo crece en altura cuando se divide la raíz.
- **Borrar:** marca la entrada como muerta; `VACUUM` la limpia después. Las páginas vacías se reciclan.
- **Deduplicación (PG 13+):** una clave repetida mil veces se guarda una sola vez, con su lista de TIDs.

### 2.3 Qué responde

| Consulta | ¿Usa B-tree? | Por qué |
|---|---|---|
| `col = 5` | ✅ | Baja hasta la hoja |
| `col < 5`, `BETWEEN`, `IN (...)` | ✅ | Baja y recorre las hojas |
| `ORDER BY col [DESC] LIMIT k` | ✅ | Las hojas ya están ordenadas: no hace falta `Sort` |
| `MIN(col)`, `MAX(col)` | ✅ | Primera o última hoja |
| `col LIKE 'abc%'` | ✅ con `text_pattern_ops` o collation `C` | El prefijo es el rango `['abc', 'abd')` |
| `col LIKE '%abc'` | ❌ | No es un prefijo: puede estar en cualquier lugar del orden |
| `lower(col) = 'x'` | ❌, salvo con un índice sobre la expresión `(lower(col))` | El índice guarda `col`, no `lower(col)` |
| Índice `(a, b)` con `WHERE b = 1` | ❌ en general | Está ordenado primero por `a`: `b` está disperso |

**Índice compuesto `(apellido, nombre)`** es como una guía telefónica: sirve para buscar por apellido, o por apellido y nombre, pero no solo por nombre.

### 2.4 Ejemplo (`indices/btree.sql`)

```sql
CREATE INDEX idx_alumnos_nota ON alumnos USING btree (nota);
SELECT apellido, nota FROM alumnos ORDER BY nota DESC LIMIT 5;
```
```
Limit
  ->  Index Scan Backward using idx_alumnos_nota on alumnos    -- recorre las hojas al revés, sin Sort
```

```sql
CREATE INDEX idx_alumnos_apellido ON alumnos (apellido text_pattern_ops);
SELECT * FROM alumnos WHERE apellido LIKE 'Rojas123%';
```
```
Index Scan using idx_alumnos_apellido on alumnos
  Index Cond: ((apellido ~>=~ 'Rojas123') AND (apellido ~<~ 'Rojas124'))   -- prefijo convertido en rango
  Filter: (apellido ~~ 'Rojas123%')
```

### 2.5 Cuándo usarlo

Es el **tipo por defecto** y la respuesta correcta en la gran mayoría de casos: claves primarias, `UNIQUE`, claves foráneas, fechas, rangos, columnas por las que se ordena. Si no hay una razón concreta para elegir otro, se usa B-tree.

---

## 3. Hash

### 3.1 Cómo es por dentro

```
                 ┌────────────┐
  página 0       │  metapágina│  cantidad de buckets, máscaras, ...
                 └────────────┘
  hash('ab12…') = 0x9F3A_51C2      →  bucket = hash & máscara = 2

  bucket 0 ┌─────────────────────────┐
           │ (0x1A..,TID) (0x5C..,TID)│
  bucket 1 ├─────────────────────────┤      ┌──────────────────┐
           │ (…) (…) (…) (…) LLENO   │ ───► │ página overflow  │
  bucket 2 ├─────────────────────────┤      └──────────────────┘
           │ (0x9F3A51C2, (3,7))  ◄───── se busca aquí y solo aquí
  bucket 3 ├─────────────────────────┤
           │                         │
           └─────────────────────────┘
```

- **Metapágina:** guarda cuántos buckets hay y la máscara para calcular el bucket.
- **Buckets:** cada uno es una página. Una entrada guarda **solo el código hash de 32 bits** y el TID, **no la clave**. Por eso el índice ocupa lo mismo para una clave de 4 bytes que para una de 500.
- **Overflow:** si un bucket se llena, se le encadena una página extra.
- **Crecimiento (hashing lineal):** cuando hay demasiadas entradas por bucket, se divide **un bucket a la vez** y no se rehace toda la tabla. Así el costo de crecer se reparte entre las inserciones.
- **Búsqueda:** calcula el hash del valor, va al bucket, compara los códigos y, por cada coincidencia, **va al heap a comparar la clave real**, porque dos claves distintas pueden tener el mismo hash (colisión).
- Desde **PostgreSQL 10** se registra en el WAL, así que es seguro ante caídas y se replica. Antes no lo era, y por eso la documentación vieja desaconseja usarlo.

```mermaid
flowchart LR
    V["WHERE token = 'ab12…'"] --> H["hash('ab12…') = 0x9F3A51C2"]
    H --> B["bucket 2"]
    B --> C{"¿código == 0x9F3A51C2?"}
    C -- sí --> HEAP["heap: ¿token == 'ab12…'?<br/>(descarta colisiones)"]
    C -- no --> SKIP["siguiente entrada"]
```

### 3.2 Qué responde

| Consulta | ¿Usa Hash? |
|---|---|
| `col = valor` | ✅ O(1) promedio |
| `col IN (a, b, c)` | ✅ una búsqueda por valor |
| `<`, `>`, `BETWEEN`, `ORDER BY`, `LIKE` | ❌ el hash desordena a propósito: `hash(5)` y `hash(6)` no tienen relación |
| `UNIQUE` / `PRIMARY KEY` | ❌ no está soportado |
| Varias columnas | ❌ solo una columna |
| Index Only Scan | ❌ no guarda la clave, siempre tiene que ir al heap |

### 3.3 Ejemplo (`indices/hash.sql`)

```sql
CREATE INDEX idx_sesiones_token_hash ON sesiones USING hash (token);
SELECT usuario FROM sesiones WHERE token = md5('4242');
```
```
Index Scan using idx_sesiones_token_hash on sesiones
  Index Cond: (token = 'fe7ecc4de28b2c83c016b5c6c2acd826'::text)
```
```sql
SELECT count(*) FROM sesiones WHERE token > 'f';
```
```
Seq Scan on sesiones   Filter: (token > 'f'::text)      -- el hash no sirve para rangos
```
```
ERROR:  access method "hash" does not support unique indexes

         indice           | tamano          (100 000 tokens md5 de 32 caracteres)
--------------------------+---------
 idx_sesiones_token_hash  | 4112 kB
 idx_sesiones_token_btree | 5792 kB
```

### 3.4 Cuándo usarlo

Solo cuando se cumplen **todas** estas condiciones:

1. La columna se consulta **únicamente** con `=`.
2. La clave es **larga**: tokens, URLs, hashes, UUID en texto. Ahí el ahorro de tamaño importa.
3. No se necesita `UNIQUE`.

Si la clave es corta (`int`, `bigint`), el B-tree ocupa casi lo mismo, es O(log n) con 3 o 4 páginas y además sirve para rangos. En la práctica la diferencia de velocidad es pequeña, así que la ventaja real del hash es el tamaño.

> Relación con el proyecto: `HashTable` (`containers/hashing/hashtable.h`) tiene la interfaz de un mapa, pero por dentro es un **AVL**. Se parece más a un B-tree (O(log n) y ordenada) que a este índice hash (O(1) y sin orden).

---

## 4. GiST

### 4.1 Qué es

GiST (*Generalized Search Tree*) no es un índice concreto sino un **molde** de árbol balanceado. El molde pone la estructura (páginas, balanceo, concurrencia, WAL) y cada tipo de dato aporta unas pocas funciones que dicen cómo resumir y comparar sus valores. Con el mismo molde se construyen:

| Tipo de dato | Árbol resultante | Resumen de cada nodo |
|---|---|---|
| `point`, `box`, `polygon`, PostGIS `geometry` | R-tree | Rectángulo mínimo que contiene a todos sus hijos |
| `tstzrange`, `int4range`, … | árbol de intervalos | Rango que cubre a todos sus hijos |
| `tsvector` (texto completo) | árbol de firmas | Mapa de bits con las palabras de sus hijos |
| `int`, `text` con `btree_gist` | B-tree emulado | Intervalo [mín, máx] |

### 4.2 Cómo es por dentro (R-tree de puntos)

Cada nodo interno guarda, por cada hijo, una **caja (MBR) que encierra todo lo que hay debajo**. A diferencia del B-tree, **las cajas de hermanos pueden solaparse**.

```
  Plano 1000 x 1000                         Árbol
  ┌──────────────────────────────┐
  │ R1 ┌──────────┐              │                 ┌───────────┐
  │    │ •   •    │   R2┌───────┐│        raíz     │  R1 │ R2  │
  │    │   •  ┌───┼─────┼──┐    ││                 └──┬─────┬──┘
  │    │ •    │ Q │  •  │• │ •  ││                    │     │
  │    └──────┼───┘     │  │    ││            ┌───────▼┐  ┌─▼──────┐
  │           └─────────┼──┘    ││   hojas    │ • • • •│  │ • • • •│
  │                     └───────┘│            └────────┘  └────────┘
  └──────────────────────────────┘
  Q = zona consultada: toca R1 y R2 → baja por los dos
```

La búsqueda baja por **todos** los hijos cuya caja *podría* contener resultados. Por eso, en el peor caso, recorre varias ramas, y su costo no es un O(log n) estricto como en el B-tree.

### 4.3 Las funciones que define cada tipo

| Función | Pregunta que responde | Se usa en |
|---|---|---|
| `consistent` | ¿Puede este subárbol tener resultados para la consulta? | Búsqueda: decide por qué ramas bajar |
| `union` | ¿Cuál es el resumen (caja) de este grupo? | Actualizar el padre tras insertar |
| `penalty` | ¿Cuánto crece la caja si meto aquí el nuevo valor? | Inserción: elige el hijo que menos crece |
| `picksplit` | ¿Cómo divido una página llena en dos grupos? | Inserción: división de páginas |
| `distance` | ¿Qué tan lejos está este subárbol del punto dado? | Vecinos más cercanos (`<->`) |
| `compress` / `decompress` / `same` / `fetch` | Formato guardado e igualdad | Internas |

```mermaid
flowchart TD
    I["Insertar punto P"] --> R["raíz"]
    R --> PEN{"penalty: ¿qué caja<br/>crece menos con P?"}
    PEN --> H["hoja elegida"]
    H --> F{"¿cabe?"}
    F -- sí --> U["insertar y ajustar las cajas<br/>de los ancestros (union)"]
    F -- no --> S["picksplit: dividir en 2 grupos<br/>con cajas que se solapen poco"]
    S --> U
```

**Lossy:** como los nodos guardan resúmenes, el índice puede devolver candidatos de más. Por eso los planes de GiST suelen incluir `Recheck Cond`: PostgreSQL vuelve a verificar la condición contra la fila real.

### 4.4 Vecinos más cercanos (KNN)

`ORDER BY ubicacion <-> point(500,500) LIMIT 3` no calcula la distancia de las 100 000 filas. GiST mantiene una **cola de prioridad** (un heap, como `containers/trees/Heap.h`) con nodos y puntos ordenados por distancia mínima posible:

```
cola: [R1 (dist mín 3)], [R2 (dist mín 40)]
  saca R1 → mete sus hijos  [p7 (1.6)], [p2 (1.7)], [R2 (40)], [p9 (55)]
  saca p7 → resultado 1
  saca p2 → resultado 2
  ...       R2 nunca se abre si ya hay 3 resultados más cerca que 40
```

### 4.5 Restricciones de exclusión

Un `UNIQUE` solo puede decir "no hay dos filas **iguales**". `EXCLUDE` generaliza la idea a "no hay dos filas que cumplan **este operador**", y GiST es el índice que puede responder rápido "¿hay alguna fila que se solape?":

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;     -- para poder usar "aula WITH =" en GiST
CREATE TABLE reservas (
    aula    int       NOT NULL,
    horario tstzrange NOT NULL,
    EXCLUDE USING gist (aula WITH =, horario WITH &&)
);
```

```
aula 101   08:00 ████████████ 10:00
aula 101                      10:00 ████████████ 12:00    OK: [08,10) y [10,12) no se solapan
aula 102   08:00 ████████████ 10:00                       OK: otra aula
aula 101          09:00 ████████████ 11:00                ✗ se solapa con 08-10 → ERROR
```
```
ERROR:  conflicting key value violates exclusion constraint "reservas_aula_horario_excl"
DETAIL:  Key (aula, horario)=(101, [09:00, 11:00)) conflicts with existing key (aula, horario)=(101, [08:00, 10:00)).
```

### 4.6 Ejemplo (`indices/gist.sql`)

```sql
CREATE INDEX idx_tiendas_ubicacion ON tiendas USING gist (ubicacion);

SELECT count(*) FROM tiendas WHERE ubicacion <@ box(point(100,100), point(120,120));
SELECT nombre FROM tiendas ORDER BY ubicacion <-> point(500, 500) LIMIT 3;
```
```
Bitmap Heap Scan on tiendas
  Recheck Cond: (ubicacion <@ '(120,120),(100,100)'::box)       -- lossy: verifica de nuevo
  ->  Bitmap Index Scan on idx_tiendas_ubicacion

Limit
  ->  Index Scan using idx_tiendas_ubicacion on tiendas
        Order By: (ubicacion <-> '(500,500)'::point)             -- KNN: ya sale ordenado por distancia
```

### 4.7 Operadores frecuentes

| Operador | Significado | Ejemplo |
|---|---|---|
| `&&` | se solapa con | `horario && '[09:00,10:00)'` |
| `@>` | contiene | `zona @> punto` |
| `<@` | está contenido en | `punto <@ zona` |
| `<->` | distancia (para `ORDER BY`) | `ORDER BY ubicacion <-> punto` |
| `@@` | coincide con la búsqueda de texto | `doc @@ to_tsquery('arbol & avl')` |

### 4.8 Cuándo usarlo

- Datos **espaciales**: puntos, zonas, mapas (con PostGIS es el índice estándar).
- **Rangos** de fechas, horas o números con consultas de solapamiento o contención.
- **Vecinos más cercanos**: "las 10 tiendas más cerca de mí".
- **Restricciones `EXCLUDE`**: reservas, turnos, asignaciones que no deben chocar.
- Búsqueda de texto completo cuando hay muchas escrituras. Si casi solo se lee, suele convenir GIN.

No sirve para una columna escalar común (`int`, `text`) con `=` o `<`; para eso está el B-tree.

---

## 5. Comparación

| | B-tree | Hash | GiST |
|---|---|---|---|
| Estructura | Árbol balanceado de páginas, hojas ordenadas y enlazadas | Buckets + overflow + metapágina | Árbol balanceado de resúmenes que pueden solaparse |
| Guarda la clave | Sí | No, solo el hash de 32 bits | Un resumen (puede ser lossy) |
| Búsqueda | O(log_f n), con f ≈ cientos | O(1) promedio | O(log n) típico; puede recorrer varias ramas |
| Operadores | `= < > BETWEEN IN LIKE 'x%' ORDER BY` | `=` | Según el tipo: `&& @> <@ <-> @@` |
| UNIQUE | ✅ | ❌ | ❌ (pero `EXCLUDE` ✅) |
| Varias columnas | ✅ | ❌ | ✅ |
| Index Only Scan | ✅ | ❌ | Según el tipo |
| Equivalente en el proyecto | `AVLTree`, `docs/09_btree.md` | Una tabla hash real (no la `HashTable` del repo, que es un AVL) | Un árbol como `BinaryTree` cuyo nodo guarda una caja en lugar de una clave |

```mermaid
flowchart TD
    Q["¿Qué pregunta hace la consulta?"] --> E{"¿Solapamiento, contención,<br/>cercanía o EXCLUDE?"}
    E -- sí --> GIST["GiST"]
    E -- no --> R{"¿Rangos, orden, LIKE 'x%',<br/>UNIQUE o varias columnas?"}
    R -- sí --> BT["B-tree"]
    R -- "no: solo =" --> L{"¿Clave larga y el<br/>tamaño del índice importa?"}
    L -- sí --> HASH["Hash"]
    L -- no --> BT
```

## 6. Cómo comprobarlo

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT ...;    -- plan real, tiempos y páginas leídas
SELECT pg_size_pretty(pg_relation_size('nombre_indice'));
SELECT indexrelname, idx_scan FROM pg_stat_user_indexes;   -- índices que nunca se usan (idx_scan = 0)
```

Con pocas filas, o si la condición devuelve una parte grande de la tabla, PostgreSQL prefiere un `Seq Scan` aunque exista el índice. Leer páginas en orden es más barato que saltar al heap por cada TID. Por eso los scripts insertan 500 000 filas (100 000 en `reservas_log`) y ejecutan `ANALYZE` antes de `EXPLAIN`.

---

## 7. Guía de los scripts de `indices/`

Los tres scripts siguen el mismo esquema: **crear tabla grande → medir SIN índice → crear índice → medir CON índice → mostrar los casos donde el índice no ayuda → `ROLLBACK`**. Se ejecutan así:

```bash
psql -d <base> -f indices/btree.sql
psql -d <base> -f indices/hash.sql
psql -d <base> -f indices/gist.sql      # necesita poder hacer CREATE EXTENSION btree_gist (contrib)
```

### 7.1 Comandos que se repiten en los tres scripts

| Comando | Para qué sirve |
|---|---|
| `\timing on` | Comando de `psql` (no es SQL): imprime el tiempo de cada sentencia. |
| `BEGIN; … ROLLBACK;` | Todo ocurre en una transacción que se deshace al final: las tablas, índices y extensiones creados desaparecen y la base queda como estaba. |
| `generate_series(1, N)` | Genera los números 1..N como filas. Es la forma de fabricar 500 000 filas con un solo `INSERT … SELECT`. |
| `ANALYZE tabla` | Recalcula las estadísticas (cuántas filas, cómo se distribuyen los valores). Sin esto el planificador decide con datos viejos. Se ejecuta antes de medir y otra vez después de crear cada índice. |
| `EXPLAIN (ANALYZE, BUFFERS) consulta` | **Ejecuta** la consulta y muestra el plan real: tipo de scan, filas, tiempo (`Execution Time`) y páginas leídas (`Buffers: shared hit/read`). |
| `consulta` (sin `EXPLAIN`) | Cada `EXPLAIN` va seguido de la misma consulta normal, para comprobar que **el resultado es idéntico** con y sin índice: el índice cambia el costo, nunca la respuesta. |
| `CREATE INDEX nombre ON tabla USING tipo (columnas)` | Crea el índice. Sin `USING` es un B-tree. |
| `SAVEPOINT x` / `ROLLBACK TO x` | Punto de retorno dentro de la transacción. Se usa para probar una sentencia que **falla a propósito** sin abortar todo el script. |

Cómo leer el resultado de `EXPLAIN`: se busca el **nodo del scan** (`Seq Scan`, `Index Scan`, `Bitmap Index Scan`, `Index Only Scan`), el `Execution Time` al final, y en `Buffers` cuántas páginas tocó. Un buen índice baja el tiempo de decenas de ms a menos de 1 ms y las páginas leídas de miles a unas pocas.

### 7.2 `btree.sql`: igualdad, rangos, orden, prefijo y compuesto

**Datos.** Tabla `alumnos(id, codigo, apellido, ciclo, nota, promedio)` con 500 000 filas:

| Columna | Cómo se genera | Qué produce |
|---|---|---|
| `codigo` | `'2026' \|\| lpad(i::text, 6, '0')` | Texto único, p. ej. `2026250000` (`lpad` rellena con ceros a la izquierda) |
| `apellido` | `(ARRAY['Perez',…])[1 + i % 5] \|\| i` | Uno de 5 apellidos + número: `Rojas250000` (arrays en SQL empiezan en 1) |
| `ciclo` | `1 + (i % 10)` | 10 valores, del 1 al 10 |
| `nota` | `i % 21` | 21 valores, del 0 al 20 |
| `promedio` | `round(((i % 2001) / 100.0)::numeric, 2)` | De 0.00 a 20.00 con 2 decimales |

**Índices creados (Parte 2):**

```sql
CREATE UNIQUE INDEX idx_alumnos_codigo ON alumnos USING btree (codigo);
CREATE INDEX idx_alumnos_promedio ON alumnos USING btree (promedio DESC, codigo ASC);
CREATE INDEX idx_alumnos_apellido ON alumnos (apellido text_pattern_ops);
CREATE INDEX idx_alumnos_ciclo_nota ON alumnos (ciclo, nota);
```

- `UNIQUE`: además de acelerar, **impide** códigos repetidos. Solo el B-tree lo permite.
- `promedio DESC, codigo ASC`: el índice se guarda en ese orden exacto, para que un `ORDER BY promedio DESC, codigo ASC` lo lea sin ordenar. Si el `ORDER BY` pidiera otra combinación de sentidos, no serviría.
- `text_pattern_ops`: clase de operadores que compara byte a byte; necesaria para `LIKE 'abc%'` si la base no usa collation `C`.
- `(ciclo, nota)`: compuesto, `ciclo` es la columna principal.

**Qué prueban las 5 consultas** (Parte 1 sin índice → Parte 3 con índice):

| # | Consulta | Sin índice | Con índice | Qué demuestra |
|---|---|---|---|---|
| 1 | `WHERE codigo = '2026250000'` | `Seq Scan` (lee las 500 000 filas) | `Index Scan` en `idx_alumnos_codigo`, ~0.05 ms | Igualdad: baja por 3 niveles y llega a la fila. |
| 2 | `WHERE promedio BETWEEN 19.90 AND 20.00` (~0.5 %) | `Seq Scan` | `Index Only Scan` o `Bitmap Index Scan` | Rango: baja una vez y avanza por las hojas enlazadas. |
| 3 | `ORDER BY promedio DESC, codigo ASC LIMIT 5` | `Seq Scan` + `Sort` de toda la tabla (top-N heapsort) | `Index Scan`/`Index Only Scan` sin `Sort` | Las hojas ya están ordenadas: lee solo las primeras 5 entradas. |
| 4 | `WHERE apellido LIKE 'Rojas2500%' ORDER BY apellido LIMIT 5` | `Seq Scan` + orden | `Index Scan` con rango `['Rojas2500','Rojas2501')` | Un prefijo se convierte en rango; el orden sale gratis. |
| 5 | `WHERE ciclo = 3 AND nota = 20` | `Seq Scan` con filtro | `Bitmap Index Scan` / `Index Only Scan` en `(ciclo, nota)` | Compuesto: ambas condiciones se resuelven dentro del índice. |

**Parte 4: cuándo el B-tree NO se usa** (solo `EXPLAIN`, vuelve a `Seq Scan` aunque los índices existen):

| Consulta | Por qué falla |
|---|---|
| `apellido LIKE '%25000'` | El comodín al inicio no es un prefijo: no corresponde a ningún rango del orden alfabético. |
| `ciclo + 0 = 3 AND nota = 20` | El índice guarda `ciclo`, no `ciclo + 0`. Una expresión sobre la columna impide usarlo (solución: indexar la expresión). |
| `WHERE nota = 20` | `nota` es la **segunda** columna de `(ciclo, nota)`. Dentro de cada `ciclo` las notas están ordenadas, pero en todo el índice están dispersas. |

> El resultado de la Parte 4 depende de las estadísticas: PostgreSQL puede usar el índice compuesto con un *skip scan* (PG 18) o recorrerlo entero, pero nunca lo hace tan bien como cuando se filtra por la primera columna. Se compara el `Execution Time` y las páginas leídas contra la consulta 5.

### 7.3 `hash.sql`: solo igualdad, y por qué solo eso

**Datos.** Tabla `sesiones(token, usuario, creada)` con 500 000 filas. `token = md5(i::text)` es una cadena hexadecimal de 32 caracteres (clave larga); `usuario = i % 10000`; `creada` toma `now()` por defecto.

**Índice principal:**

```sql
CREATE INDEX idx_sesiones_token_hash ON sesiones USING hash (token);
```

**Qué prueban:**

| Parte | Consulta | Resultado esperado | Qué demuestra |
|---|---|---|---|
| 1 → 2 | `WHERE token = md5('250000')` | `Seq Scan` → `Index Scan` en el hash, < 1 ms | Igualdad en O(1): calcula el hash, va al bucket, confirma en el heap. |
| 1 → 2 | `WHERE token IN (md5('10'), md5('250000'), md5('499999')) ORDER BY usuario` | `Seq Scan` → `Bitmap Index Scan` | `IN` se reduce a una búsqueda por valor, y sus TIDs se juntan en un bitmap. |
| 3.1 | `WHERE token > 'ff'` | `Seq Scan` | El hash desordena: no sirve para rangos. |
| 3.2 | `ORDER BY token LIMIT 5` | `Seq Scan` + `Sort` | Tampoco sirve para ordenar. |
| 3.3 | `CREATE UNIQUE INDEX … USING hash` | `ERROR: access method "hash" does not support unique indexes` | Hash no soporta `UNIQUE`. El `SAVEPOINT` captura el error y el script sigue. |
| 3.4 | Se crea además `idx_sesiones_token_btree` y se repiten 3.1 y 3.2 | Ahora usan el B-tree (`Index Only Scan` / `Index Scan`) | Para rangos y orden el B-tree sí sirve. |
| final | `pg_class` + `pg_size_pretty(pg_relation_size(oid))` | Hash ≈ 4112 kB, B-tree ≈ 5792 kB (con 100 000 tokens) | El hash guarda solo 4 bytes por clave; el B-tree guarda los 32 caracteres. |

Detalle de la consulta de tamaño: `pg_class` es el catálogo de PostgreSQL con una fila por tabla/índice; `relname` es su nombre, `oid` su identificador, `pg_relation_size` devuelve bytes y `pg_size_pretty` los muestra como kB/MB.

> El tamaño exacto cambia con la cantidad de filas y la versión; lo que debe verse es que **el hash es más pequeño que el B-tree** con claves largas.

### 7.4 `gist.sql`: geometría, rangos de tiempo y exclusión

Tiene dos bloques independientes.

**Bloque 1: puntos en el plano (`tiendas`).**

```sql
SELECT setseed(0.42);
INSERT INTO tiendas (nombre, ubicacion)
SELECT 'Tienda ' || i, point(random() * 1000, random() * 1000)
FROM generate_series(1, 500000) AS i;
CREATE INDEX idx_tiendas_ubicacion ON tiendas USING gist (ubicacion);
```

- `setseed(0.42)` fija la semilla de `random()` para que los puntos sean **los mismos en cada ejecución** y los conteos sean reproducibles.
- `point(x, y)` es un tipo nativo; `box(point(100,100), point(110,110))` es el rectángulo de la zona consultada.

| Consulta | Sin índice | Con GiST | Qué demuestra |
|---|---|---|---|
| `WHERE ubicacion <@ box(...)` (zona 10×10 sobre 1000×1000, ~0.01 % de la tabla) | `Seq Scan` | `Bitmap Index Scan` + `Recheck Cond`, < 1 ms | Contención: solo baja por las cajas que tocan la zona. `Recheck` porque el índice es *lossy*. |
| `ORDER BY ubicacion <-> point(500, 500) LIMIT 5` | `Seq Scan` + `Sort` (calcula 500 000 distancias) | `Index Scan` con `Order By: (ubicacion <-> …)` | KNN: la cola de prioridad entrega los 5 más cercanos ya ordenados. |

`round((ubicacion <-> point(500,500))::numeric, 4)` solo formatea la distancia (`<->` devuelve `float8`; se convierte a `numeric` porque `round` con decimales lo exige).

**Bloque 2: rangos de tiempo (`reservas_log` y `reservas`).**

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;
```

`int` no trae soporte GiST de serie; esta extensión lo agrega para poder escribir `aula` dentro de un índice GiST. Como todo está en la transacción, la extensión también se deshace.

- **`reservas_log`**: 100 000 reservas en 100 aulas. `tstzrange(inicio, fin)` es un rango de `timestamptz` con `[inicio, fin)` por defecto (cerrado a la izquierda, abierto a la derecha). Cada aula tiene reservas de 1 hora que empiezan cada 2 horas, así que **no se solapan**.
- Consulta: `WHERE aula = 15 AND horario && tstzrange('2026-03-10 08:30+00', '2026-03-10 11:30+00') ORDER BY horario`. `&&` significa *se solapa con*.
- Sin índice: `Seq Scan`. Con `CREATE INDEX … USING gist (aula, horario)`: `Index Scan`/`Bitmap Index Scan` que resuelve `aula =` y `horario &&` **en el mismo índice** (por eso hace falta `btree_gist`).

**`reservas` y `EXCLUDE`:**

```sql
EXCLUDE USING gist (aula WITH =, horario WITH &&)
```

Se lee: "no puede haber dos filas con la **misma** `aula` **y** `horario` que se **solape**". El script inserta tres filas válidas y una cuarta que choca:

| Fila | Resultado | Motivo |
|---|---|---|
| (101, 08:00–10:00) | OK | Primera. |
| (101, 10:00–12:00) | OK | Empieza donde termina la anterior; el rango `[ )` excluye el extremo final, no hay solapamiento. |
| (102, 08:00–10:00) | OK | Otra aula. |
| (101, 09:00–11:00) | **ERROR** `conflicting key value violates exclusion constraint "reservas_aula_horario_excl"` | Se solapa con 08:00–10:00 en el aula 101. `SAVEPOINT` / `ROLLBACK TO` revierten solo este `INSERT`. |

Al final, un `SELECT … WHERE horario && …` confirma que en la tabla solo quedaron las 3 filas válidas: la que falló **no** se insertó.

### 7.5 Resumen: qué demuestra cada script

| Script | Tesis que demuestra | Evidencia |
|---|---|---|
| `btree.sql` | El B-tree sirve para igualdad, rangos, orden, prefijos y compuestos, pero **depende de cómo se escribe la consulta**. | `Seq Scan` → `Index Scan` en 5 consultas; y 3 casos donde vuelve a `Seq Scan`. |
| `hash.sql` | El hash solo sirve para `=` y su ventaja real es el **tamaño** con claves largas. | `Index Scan` solo en `=`/`IN`; error en `UNIQUE`; tamaño hash < B-tree. |
| `gist.sql` | GiST responde preguntas **sin orden lineal** (zona, cercanía, solapamiento) y permite `EXCLUDE`. | `Bitmap Index Scan` con `Recheck`, KNN sin `Sort`, y un `INSERT` rechazado por solapamiento. |
