<?php

namespace App\Support;

use Illuminate\Routing\ResponseFactory as BaseResponseFactory;

class Utf8ResponseFactory extends BaseResponseFactory
{
    public function json($data = [], $status = 200, array $headers = [], $options = 0)
    {
        return parent::json($data, $status, $headers, $options | JSON_UNESCAPED_UNICODE);
    }

    public function jsonp($callback, $data = [], $status = 200, array $headers = [], $options = 0)
    {
        return parent::jsonp($callback, $data, $status, $headers, $options | JSON_UNESCAPED_UNICODE);
    }
}