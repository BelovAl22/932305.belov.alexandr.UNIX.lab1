#!/bin/sh
#
# build.sh - сборка одного исходного файла (C, C++ или LaTeX).
#
# Использование:  ./build.sh ИСХОДНЫЙ_ФАЙЛ
#
# В исходном файле должен быть комментарий с ключевым словом "Output:",
# после которого записано имя результата:
#     // Output: hello          (C / C++)
#     /* Output: hello */       (C / C++)
#     % Output: report.pdf      (TeX)
# После успешной сборки файл с этим именем появится рядом с исходником.
#
# Коды возврата:
#   0      успех
#   1      неверный вызов (нет аргумента или их слишком много)
#   2      исходный файл не найден или не читается
#   3      неподдерживаемый тип файла (нужен .c, .cpp, .cc, .cxx или .tex)
#   4      в файле нет комментария "Output:" или имя в нём некорректно
#   5      в системе нет нужного компилятора (cc / c++ / pdflatex)
#   6      не удалось создать временный каталог (mktemp)
#   7      исходный файл не удалось собрать (ошибка компиляции)
#   8      сборка прошла, но результат не удалось положить рядом с исходником
#   128+N  работа прервана сигналом N: 129 - HUP, 130 - INT (Ctrl+C),
#          131 - QUIT, 143 - TERM

PROG=${0##*/}

E_USAGE=1
E_NOSRC=2
E_BADTYPE=3
E_NOOUT=4
E_NOTOOL=5
E_TMP=6
E_BUILD=7
E_COPY=8

WORK=""    # временный каталог, в котором идёт сборка
CHILD=""   # PID компилятора, пока он работает

usage() {
    echo "Использование: $PROG ИСХОДНЫЙ_ФАЙЛ"
    echo "Поддерживаются: .c, .cpp/.cc/.cxx, .tex"
    echo "В файле должен быть комментарий вида 'Output: имя_результата'."
}

# die КОД СООБЩЕНИЕ... - вывести сообщение об ошибке и выйти с кодом
die() {
    _code=$1
    shift
    printf '%s: %s\n' "$PROG" "$*" >&2
    exit "$_code"
}

# Уборка. Вызывается при ЛЮБОМ завершении скрипта (trap ... EXIT).
cleanup() {
    # Пока идёт уборка, новые сигналы игнорируем, чтобы её не прервали
    trap '' HUP INT QUIT TERM
    # Если компилятор ещё работает - останавливаем его
    if [ -n "$CHILD" ]; then
        kill "$CHILD" 2>/dev/null
        wait "$CHILD" 2>/dev/null
        CHILD=""
    fi
    # Удаляем временный каталог вместе со всем содержимым
    if [ -n "$WORK" ]; then
        rm -rf -- "$WORK"
    fi
}

# Обработчики: сигнал -> выход с кодом 128+N. Сам выход вызовет cleanup.
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 131' QUIT
trap 'exit 143' TERM

# run КОМАНДА... - запустить команду в фоне и дождаться её.
# Так сигнал обрабатывается сразу, а не после окончания долгой компиляции.
run() {
    "$@" &
    CHILD=$!
    wait "$CHILD"
    _status=$?
    CHILD=""
    return "$_status"
}

# find_tool ИМЯ... - вывести первую из программ, которая есть в системе
find_tool() {
    for _t in "$@"; do
        if command -v "$_t" >/dev/null 2>&1; then
            echo "$_t"
            return 0
        fi
    done
    return 1
}

# ---------- 1. Проверка аргументов и исходного файла ----------

case ${1-} in
    -h|--help) usage; exit 0 ;;
esac
[ $# -eq 1 ] || { usage >&2; exit $E_USAGE; }

SRC=$1
[ -f "$SRC" ] && [ -r "$SRC" ] || die $E_NOSRC "файл '$SRC' не найден или не читается"

# Чтобы имя, начинающееся с '-', не приняли за опцию
case $SRC in
    /*) ;;
    *) SRC=./$SRC ;;
esac

SRC_DIR=$(cd "$(dirname "$SRC")" && pwd) || die $E_NOSRC "не удалось определить каталог файла '$SRC'"
SRC_BASE=$(basename "$SRC")
SRC_ABS=$SRC_DIR/$SRC_BASE

# ---------- 2. Тип файла и нужный инструмент ----------

case $SRC_BASE in
    *.c)                    KIND=c ;;
    *.cpp|*.cc|*.cxx|*.C)   KIND=cpp ;;
    *.tex)                  KIND=tex ;;
    *) die $E_BADTYPE "неподдерживаемый тип файла '$SRC_BASE' (нужен .c, .cpp, .cc, .cxx или .tex)" ;;
esac

case $KIND in
    c)   TOOL=$(find_tool cc gcc clang)    || die $E_NOTOOL "не найден компилятор C (cc/gcc/clang)" ;;
    cpp) TOOL=$(find_tool c++ g++ clang++) || die $E_NOTOOL "не найден компилятор C++ (c++/g++/clang++)" ;;
    tex) TOOL=$(find_tool pdflatex)        || die $E_NOTOOL "не найден pdflatex" ;;
esac

# ---------- 3. Поиск комментария "Output:" ----------
# Берём первую строку, которая начинается (после пробелов) с признака
# комментария: //  /*  *  %  - и содержит "Output:". Так мы не перепутаем
# комментарий с текстом вроде printf("Output: ...").

OUT=$(grep -E '^[[:space:]]*(//|/\*|\*|%)[[:space:]]*Output:' "$SRC_ABS" \
        | head -n 1 \
        | sed 's/^.*Output:[[:space:]]*//; s/[[:space:]*].*$//')

case $OUT in
    "")      die $E_NOOUT "в файле '$SRC_BASE' нет комментария 'Output: имя_файла'" ;;
    */*|.|..) die $E_NOOUT "имя результата '$OUT' должно быть простым именем файла (без '/')" ;;
esac
[ "$OUT" != "$SRC_BASE" ] || die $E_NOOUT "имя результата совпадает с именем исходника - он был бы перезаписан"

# ---------- 4. Временный каталог ----------

WORK=$(mktemp -d "${TMPDIR:-/tmp}/build.XXXXXX") || die $E_TMP "не удалось создать временный каталог"
[ -d "$WORK" ] || die $E_TMP "mktemp не создал каталог"

# Промежуточные файлы компилятора (.s, .o и т.п.) тоже пойдут в наш каталог
TMPDIR=$WORK
export TMPDIR

# ---------- 5. Сборка (всё происходит внутри $WORK) ----------

case $KIND in
    c|cpp)
        run "$TOOL" -o "$WORK/$OUT" "$SRC_ABS" || die $E_BUILD "ошибка компиляции '$SRC_BASE'"
        RESULT=$WORK/$OUT
        ;;
    tex)
        # Чтобы \input и \includegraphics находили файлы рядом с исходником
        TEXINPUTS=$SRC_DIR:
        export TEXINPUTS
        # Два прохода: нужны для оглавления и ссылок
        for _pass in 1 2; do
            if ! run "$TOOL" -interaction=nonstopmode -halt-on-error \
                    -output-directory "$WORK" "$SRC_ABS" >"$WORK/stdout.log" 2>&1; then
                tail -n 20 "$WORK/stdout.log" >&2
                die $E_BUILD "ошибка компиляции '$SRC_BASE'"
            fi
        done
        RESULT=$WORK/${SRC_BASE%.*}.pdf
        ;;
esac

[ -f "$RESULT" ] || die $E_COPY "сборка завершилась, но результат не найден"

# ---------- 6. Результат - рядом с исходником ----------

cp "$RESULT" "$SRC_DIR/$OUT" || die $E_COPY "не удалось записать '$SRC_DIR/$OUT'"

echo "Готово: $SRC_DIR/$OUT"
exit 0   # cleanup удалит временный каталог
