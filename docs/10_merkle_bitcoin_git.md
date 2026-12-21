# Merkle en Bitcoin y en Git

Simulación interactiva (hashes reales calculados en el navegador):

- Bitcoin: https://claude.ai/artifact/DStmq2fu9DgbezjiQ7KS6S#bitcoin
- Git: https://claude.ai/artifact/DStmq2fu9DgbezjiQ7KS6S#git

Idea común: cada nodo guarda el hash de sus hijos. Si cambia un dato, cambia el hash de todos sus ancestros hasta la raíz. Comparar dos raíces basta para saber si dos conjuntos de datos son idénticos.

| | Bitcoin | Git |
|---|---|---|
| Estructura | Árbol binario de Merkle (uno por bloque) | Grafo de objetos (Merkle DAG) |
| Hoja | `txid` = SHA-256(SHA-256(tx)) | `blob` = contenido de un archivo |
| Nodo interno | `H(izq ‖ der)`, siempre 2 hijos | `tree` = lista de entradas (modo, nombre, hash), n hijos |
| Función hash | SHA-256 doble | SHA-1 (SHA-256 opcional) |
| Raíz | Merkle root, 32 bytes en la cabecera de 80 bytes | `commit`, apunta a un `tree` raíz y a su(s) padre(s) |
| Para qué | Probar que una tx está en un bloque sin bajar el bloque | Detectar qué cambió y deduplicar contenido |

---

## 1. Bitcoin

### Lógica

1. Cada transacción se convierte en una hoja: `txid = SHA256(SHA256(tx_serializada))`.
2. Se emparejan hojas de dos en dos: `padre = SHA256(SHA256(izq ‖ der))` (concatenación de los 64 bytes).
3. Si un nivel tiene cantidad impar, el último hash se **duplica** y se empareja consigo mismo.
4. Se repite hasta quedar un solo hash: la **Merkle root**, que va en la cabecera del bloque (versión, hash previo, **merkle root**, tiempo, bits, nonce = 80 bytes).
5. El minero hace proof of work sobre la cabecera, así que la raíz compromete todas las transacciones.

Detalles de implementación: los hashes se muestran en orden de bytes invertido (little-endian interno); la simulación los muestra directos para simplificar. La duplicación del último nodo permite que dos listas distintas (`[a,b,c]` y `[a,b,c,c]`) den la misma raíz (CVE-2012-2459); Bitcoin Core lo rechaza detectando hermanos idénticos.

### Prueba SPV (Merkle proof)

Un cliente ligero guarda solo cabeceras. Para verificar que una tx está en un bloque pide el camino: el hash hermano de cada nivel. Recalcula hacia arriba y compara con la raíz de la cabecera.

```
verificar(txid, prueba, raiz):
    h = txid
    for (hermano, lado) in prueba:
        h = dsha(h ‖ hermano) si lado == derecha, si no dsha(hermano ‖ h)
    return h == raiz
```

### Costos

Con `n` transacciones:

| Operación | Costo |
|---|---|
| Construir el árbol | `2n - 1` hashes dobles, `O(n)` |
| Memoria del árbol | `O(n)` nodos de 32 bytes |
| Tamaño de la prueba | `⌈log₂ n⌉ × 32` bytes |
| Verificar una prueba | `⌈log₂ n⌉` hashes dobles, `O(log n)` |
| Cambiar una tx y recalcular la raíz | `O(log n)` si se guarda el árbol |

Ejemplo: 4000 txs (un bloque típico) → prueba de 12 hashes = 384 bytes, contra 128 000 bytes de txids.

### Métodos

- `build(txids)`: construye los niveles.
- `root()`: devuelve la raíz.
- `prove(i)`: lista de (hash hermano, lado) por nivel.
- `verify(txid, prueba, raiz)`: recalcula y compara.

Cómo se corresponden con el repo (`containers/trees/merkletree.h`, `containers/hashing/sha256.h`):

| Método del algoritmo | En el repo | Costo |
|---|---|---|
| `build(txids)` | constructor `MerkleTree(first, last)` + `build()` privado | `O(n)` |
| `root()` | `root_hash()` | `O(1)` |
| `prove(i)` | `proof(i)` devuelve `Vector<ProofStep>` (`sibling`, `sibling_is_right`) | `O(log n)` |
| `verify(...)` | `static verify(bloque, proof, raiz)` | `O(log n)` |
| cambiar una tx | `update(i, bloque)` sube por `m_pParent` recalculando | `O(log n)` |
| agregar una tx | `push_back` / `append` (incremental) | `O(log n)` |
| duplicar el impar | `Hasher::duplicate_odd = true` en `BitcoinMerkleHasher` | |
| SHA-256 doble | `BitcoinMerkleHasher::combine` | 2 SHA-256 por nodo |
| orden de bytes invertido | `Sha256Digest::from_display_hex` / `display_hex` | |

### Esbozo de código (reutilizando el repo)

No hay que escribir otro árbol: `MerkleOf<Sha256Digest, BitcoinMerkleHasher>` ya es el árbol de Bitcoin (la raíz del bloque 170 coincide con la real). Solo falta el bloque y el cliente ligero. Esbozo, no compilado.

```cpp
#include "containers/trees/merkletree.h"
#include "containers/hashing/sha256.h"

using Btc = MerkleOf<Sha256Digest, BitcoinMerkleHasher>;

// txid = SHA256(SHA256(tx))
Sha256Digest txid(std::string_view raw_tx) {
  Sha256Digest once = Sha256::hash(raw_tx);
  return Sha256::hash(once.bytes.data(), once.bytes.size());
}

struct BlockHeader {            // 80 bytes en Bitcoin real
  std::uint32_t version;
  Sha256Digest prev_hash;
  Sha256Digest merkle_root;     // compromete a todas las transacciones
  std::uint32_t time, bits, nonce;
};

struct FullNode {               // guarda el bloque completo
  std::vector<Sha256Digest> ids;
  Btc tree;
  BlockHeader header;

  FullNode(const std::vector<std::string>& txs, const Sha256Digest& prev) {
    for (auto& t : txs) ids.push_back(txid(t));
    tree = Btc(ids.begin(), ids.end());                 // build(): O(n)
    header = {1, prev, tree.root_hash(), 0, 0, 0};
  }
  Btc::Proof prove(std::size_t i) const { return tree.proof(i); }   // O(log n)
};

// cliente ligero: solo conoce la cabecera
bool spv_verify(const Sha256Digest& id, const Btc::Proof& proof,
                const BlockHeader& header) {
  return Btc::verify(id, proof, header.merkle_root);    // O(log n)
}

// uso
FullNode node({"a paga a b", "b paga a c", "c paga a d"}, Sha256Digest{});
auto proof = node.prove(1);
spv_verify(node.ids[1], proof, node.header);            // true
node.tree.update(1, txid("otra"));                      // altera la tx 1
node.tree.root_hash() == node.header.merkle_root;       // false: la cabecera la delata
```

La simulación hace lo mismo: `levelsOf()` construye los niveles (`build`), el clic en una hoja calcula los hermanos (`proof`) y recalcula hacia arriba hasta comparar con la raíz (`verify`).

---

## 2. Git

Git no usa un único árbol binario. Usa un **Merkle DAG** de cuatro tipos de objeto, todos direccionados por su hash.

### Objetos

| Objeto | Contenido | Hash |
|---|---|---|
| `blob` | Bytes de un archivo (sin nombre) | `SHA1("blob <len>\0" + contenido)` |
| `tree` | Entradas `modo nombre\0hash_20_bytes`, ordenadas por nombre | `SHA1("tree <len>\0" + entradas)` |
| `commit` | `tree`, `parent`, autor, mensaje | `SHA1("commit <len>\0" + texto)` |
| `tag` | Apunta a un objeto con nombre y firma | igual |

### Lógica

1. Cada archivo es un `blob`. Dos archivos con igual contenido son el mismo objeto.
2. Cada directorio es un `tree` que lista sus hijos (blobs u otros trees) con su hash. Puede tener cualquier cantidad de hijos, no solo 2.
3. Un `commit` apunta al `tree` raíz y al commit padre. El hash del commit identifica todo el proyecto y toda su historia.
4. Al editar un archivo cambian: su blob, los trees de cada directorio en el camino hasta la raíz, y el commit nuevo. Todo lo demás se reutiliza.

### Qué se gana

- **Diff rápido**: se comparan hashes y se salta cada subárbol idéntico. Costo proporcional a lo que cambió, no al tamaño del repo.
- **Deduplicación**: un blob se almacena una sola vez aunque aparezca en mil commits.
- **Integridad**: alterar un objeto antiguo cambia el hash de todos los commits posteriores.
- **Sincronización**: `fetch`/`push` solo transfieren objetos cuyo hash el otro lado no tiene.

### Ramas, merge y rebase

Todo se hace con el mismo DAG más un puntero que **no** es de Merkle.

| Concepto | Qué es | Toca el DAG |
|---|---|---|
| Rama / tag ligero | Archivo con el hash de un commit (`refs/heads/<nombre>`). `HEAD` apunta a una rama | No. Solo cambia un puntero |
| Commit normal | Un `parent` | Crea blobs/trees nuevos y un commit |
| Merge | Commit con **dos** `parent`; su `tree` es el resultado combinado | Crea un commit; reutiliza lo que no cambió |
| Fast-forward | La rama destino es ancestro de la otra | No crea nada, mueve el puntero |
| Rebase | Copia cada commit de tu rama con otro padre | Crea commits nuevos con hash distinto; los viejos quedan huérfanos |

Lógica de cada operación:

1. **Ancestro común (merge base)**: se recorren los padres de un commit hasta encontrar uno que también sea ancestro del otro.
2. **Merge de tres vías** por archivo, con `B` = base, `O` = rama actual, `T` = rama a mezclar:
   - `O == T` → ese valor;
   - `O == B` → `T` (solo cambió la otra);
   - `T == B` → `O` (solo cambió la actual);
   - los tres distintos → conflicto.
3. **Rebase**: se listan los commits propios desde la base; para cada uno se aplica su cambio (`m3(padre_original, nueva_punta, commit)`) y se crea un commit nuevo cuyo padre es la nueva punta. Al final se mueve la rama. Los hashes cambian porque el padre forma parte del contenido que se hashea.

Costos: crear rama `O(1)`; encontrar la base `O(commits recorridos)`; merge y rebase `O(archivos)` más rehashear los trees afectados (`O(d · f)` por commit). Rebase de `k` commits crea `k` commits, y cada uno con sus trees nuevos.

### Costos

Con `d` = profundidad del archivo y `f` = archivos en cada directorio del camino:

| Operación | Costo |
|---|---|
| Hashear un archivo nuevo | `O(tamaño)` |
| Commit tras editar un archivo | `d + 2` objetos nuevos (blob, `d` trees, commit); se reescribe cada tree del camino, `O(f)` por tree |
| Diff entre dos commits | `O(cambios)`, saltando subárboles de igual hash |
| Verificar un archivo contra un commit | Hashear `d + 1` objetos, pero hay que tener las entradas completas de cada tree (no hay prueba logarítmica compacta como en Bitcoin) |
| Almacenamiento | Un objeto por contenido distinto (más compresión zlib y packfiles con deltas) |

### Métodos (comandos equivalentes)

- `git hash-object -w archivo`: crea un blob.
- `git write-tree`: crea el tree desde el índice.
- `git commit-tree <tree> -p <padre>`: crea el commit.
- `git cat-file -p <hash>`: muestra un objeto.
- `git ls-tree <hash>`: lista las entradas de un tree.
- `git diff <a> <b>`: compara por hashes de subárbol.
- `git branch <nombre>`, `git switch <nombre>`: crear y cambiar de rama (solo punteros).
- `git merge-base <a> <b>`, `git merge <rama>`, `git rebase <rama>`.

Métodos de la simulación (pestaña Git):

| Método | Qué hace |
|---|---|
| `buildDir(prefijo, archivos)` | Construye recursivamente los trees; ordena entradas como Git (carpetas con `/`) |
| `mkCommit(archivos, padres, msg)` | Hashea el commit (`tree`, líneas `parent`, autor, mensaje) y guarda una copia de los archivos |
| `doCommit()` | Crea un commit con el padre = punta de la rama activa y la mueve |
| `doBranch()` / `checkout()` | Crea una etiqueta en el commit actual / carga los archivos de otra rama |
| `anc(h)`, `isAnc(x,y)`, `mergeBase(a,b)` | Recorren los padres para saber ancestros y la base común |
| `m3(base, ours, theirs)` | Merge de tres vías por archivo; marca conflictos con `<<<<<<<` |
| `doMerge()` | Ya al día, fast-forward, o commit con dos padres |
| `doRebase()` | Copia la cadena de commits sobre otra rama (solo historia lineal) |
| `commitGraph()` / `gitGraph()` | Dibujan el historial de commits y el grafo de objetos |

### Esbozo de código (reutilizando el repo)

Se reutiliza `HashTable<Key, Value>` (AVL por dentro) como almacén de objetos direccionado por hash y como tabla de ramas, y `Sha256` para los hashes (Git permite SHA-256 en vez de SHA-1). El árbol de Merkle binario del repo no se usa aquí: un `tree` de Git es n-ario, así que el "Merkle" es el propio hash de cada `Object`. Esbozo, no compilado.

```cpp
#include "containers/hashing/hashtable.h"
#include "containers/hashing/sha256.h"
#include <deque>
#include <map>
#include <set>
#include <sstream>

using Hash = std::string;                       // hash en hexadecimal
enum class Kind { Blob, Tree, Commit };
struct Entry  { std::string name; Hash hash; bool is_dir; };
struct Object {
  Kind kind;
  std::string data;                             // blob
  std::vector<Entry> entries;                   // tree
  std::vector<Hash> parents;                    // commit
  Hash tree;                                    // commit
  std::string msg;                              // commit
};
using Files = std::map<std::string, std::string>;   // ruta -> contenido

class Repo {
  HashTable<Hash, Object> m_objects;            // direccionado por contenido
  HashTable<std::string, Hash> m_refs;          // rama -> commit (no es de Merkle)
  std::string m_head = "main";

  Hash put(const std::string& payload, Object o) {
    std::ostringstream hex;
    hex << Sha256::hash(payload);               // operator<< imprime el hex
    m_objects.insert(hex.str(), o);             // false si ya existía: deduplica
    return hex.str();
  }

  Hash write_tree(const Files& f, const std::string& prefix) {
    Object t{Kind::Tree};
    std::string payload = "tree\n";
    std::set<std::string> seen;
    for (auto& [path, content] : f) {
      if (path.rfind(prefix, 0) != 0) continue;
      std::string rest = path.substr(prefix.size());
      auto slash = rest.find('/');
      std::string name = rest.substr(0, slash);
      if (!seen.insert(name).second) continue;
      bool dir = slash != std::string::npos;
      Hash h = dir ? write_tree(f, prefix + name + "/")
                   : put("blob\n" + content, Object{Kind::Blob, content});
      t.entries.push_back({name, h, dir});
      payload += name + (dir ? "/ " : " ") + h + "\n";
    }
    return put(payload, t);
  }

public:
  Hash tip() const { return *m_refs.find(m_head); }

  Hash commit(const Files& f, const std::string& msg) {
    Object c{Kind::Commit};
    c.tree = write_tree(f, "");
    if (m_refs.contains(m_head)) c.parents = {tip()};
    c.msg = msg;
    return commit_object(c);
  }

  Hash commit_object(const Object& c) {
    std::string p = "commit\ntree " + c.tree + "\n";
    for (auto& x : c.parents) p += "parent " + x + "\n";
    Hash h = put(p + c.msg, c);
    m_refs[m_head] = h;                         // avanzar la rama
    return h;
  }

  void branch(const std::string& n) { m_refs[n] = tip(); m_head = n; }  // O(1)
  void switch_to(const std::string& n) { m_head = n; }

  std::set<Hash> ancestors(Hash h) const {
    std::set<Hash> seen;
    std::deque<Hash> q{h};
    while (!q.empty()) {
      Hash x = q.front(); q.pop_front();
      if (!seen.insert(x).second) continue;
      for (auto& p : m_objects.find(x)->parents) q.push_back(p);
    }
    return seen;
  }
  bool is_ancestor(Hash a, Hash b) const { return ancestors(b).count(a); }

  Hash merge_base(Hash a, Hash b) const {       // primer ancestro de b que también lo es de a
    auto A = ancestors(a);
    std::deque<Hash> q{b};
    while (!q.empty()) {
      Hash x = q.front(); q.pop_front();
      if (A.count(x)) return x;
      for (auto& p : m_objects.find(x)->parents) q.push_back(p);
    }
    return {};
  }

  void merge(const std::string& other) {
    Hash o = tip(), t = *m_refs.find(other);
    if (is_ancestor(t, o)) return;                          // ya al día
    if (is_ancestor(o, t)) { m_refs[m_head] = t; return; }  // fast-forward
    Files merged = merge3(files_of(merge_base(o, t)), files_of(o), files_of(t));
    Object c{Kind::Commit};
    c.tree = write_tree(merged, "");
    c.parents = {o, t};                                     // dos padres: de ahí el DAG
    c.msg = "merge " + other;
    commit_object(c);
  }

  void rebase(const std::string& onto) {
    Hash o = tip(), t = *m_refs.find(onto);
    Hash base = merge_base(o, t);
    std::vector<Hash> chain;                                // commits propios, viejo -> nuevo
    for (Hash h = o; h != base; h = m_objects.find(h)->parents[0]) chain.insert(chain.begin(), h);
    m_refs[m_head] = t;
    for (Hash h : chain) {                                  // copiar uno a uno
      const Object* c = m_objects.find(h);
      Files patched = merge3(files_of(c->parents[0]), files_of(tip()), files_of(h));
      Object n{Kind::Commit};
      n.tree = write_tree(patched, "");
      n.parents = {tip()};                                  // otro padre => otro hash
      n.msg = c->msg;
      commit_object(n);
    }                                                       // los originales quedan huérfanos
  }

  Files files_of(Hash commit) const;                        // aplanar el tree del commit
  static Files merge3(const Files& base, const Files& ours, const Files& theirs);
};
```

`merge3` implementa la tabla de tres vías de arriba, igual que `m3()` de la simulación.

---

## 3. Comparación de costos

| Aspecto | Bitcoin | Git |
|---|---|---|
| Aridad | 2 | variable |
| Altura | `log₂ n` | profundidad de carpetas |
| Prueba de pertenencia | `O(log n)` hashes, compacta | Camino de trees completos |
| Actualización | `O(log n)` | `O(d · f)` |
| Resistencia a colisión | SHA-256 (sin ataques prácticos) | SHA-1 roto en teoría (SHAttered); Git usa detección de colisiones y migra a SHA-256 |
| Hoja duplicada | Sí, cuando el nivel es impar | No aplica |

## 4. Cómo usar la simulación

**Bitcoin**: edita cualquier transacción y observa cómo cambia la raíz y todo el camino hasta ella. Haz clic en una hoja: en naranja el camino, en violeta los hermanos que forman la prueba SPV. Agrega una tx para tener un nivel impar y ver la duplicación del último nodo.

**Git**:
1. Haz un commit con el estado inicial y edita un archivo. Los objetos naranjas son los únicos que se reescriben (blob, trees del camino, commit); el contador muestra cuántos se reutilizan.
2. Agrega o borra archivos con rutas como `src/lib/hash.h` para ver cómo nacen trees nuevos.
3. Crea una rama, haz commits en ella y en `main`, y mira el grafo de historial: cada flecha va al padre.
4. Haz merge: si una rama solo está adelantada, hay fast-forward (no se crea nada); si ambas avanzaron, aparece un commit con dos padres.
5. Haz rebase de una rama sobre otra: los commits se copian con hash nuevo y los originales quedan huérfanos con borde punteado.

## 5. Preguntas típicas

- **¿Por qué Bitcoin usa árbol binario y Git no?** Bitcoin necesita pruebas cortas de pertenencia; Git necesita representar directorios, que tienen cantidad arbitraria de entradas.
- **¿Por qué el hash de un blob no incluye el nombre?** Para que el mismo contenido en dos rutas sea el mismo objeto; el nombre vive en el tree.
- **¿Qué pasa si cambio un commit viejo?** Cambia su hash y, en cadena, el de todos los descendientes.
- **¿Una rama es un objeto Merkle?** No. Es un puntero mutable a un commit; el DAG solo contiene objetos inmutables.
- **¿Por qué un rebase cambia los hashes y un merge no?** El merge agrega un commit y deja los viejos intactos. El rebase crea copias con otro padre, y el padre forma parte del hash del commit.
- **¿Cuándo un merge no crea commit?** En el fast-forward: la rama destino solo avanza su puntero.
