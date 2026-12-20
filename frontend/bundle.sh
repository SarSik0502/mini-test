#!/bin/sh
set -eu
cd /usr/share/nginx/html
{
    sed '/<link rel="stylesheet"/,$d' index.html
    echo '<style>'
    cat styles.css
    echo '</style>'
    sed -n '/<link rel="icon"/,/<script src=/ { /<script src=/!p; }' index.html
    echo '<script>'
    cat app.js quiz.js access.js
    echo '</script></body></html>'
} > bundle.html
mv bundle.html index.html
cp index.html quiz.html
cp index.html users.html
