/*
Copyright (c) 2013 Albert "Alberth" Hofkamp

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/
#include <cstdio>
#include <cstdlib>
#include <cassert>
#include "output.h"

DataBlock::DataBlock()
{
    m_iUsed = 0;
}

bool DataBlock::Full()
{
    return m_iUsed == BUF_SIZE;
}

void DataBlock::Add(unsigned char byte)
{
    assert(m_iUsed < BUF_SIZE);
    buffer[m_iUsed++] = byte;
}

void DataBlock::Write(FILE *handle)
{
    if (fwrite(buffer, 1, m_iUsed, handle) != (size_t)m_iUsed)
    {
        fprintf(stderr, "Writing output failed!\n");
        exit(1);
    }
}

void Output::Uint16(int iValue)
{
    Uint8(iValue & 0xFF);
    Uint8((iValue >> 8) & 0xFF);
}

void Output::Uint8(unsigned char byte)
{
    if (blocks.empty() || blocks.back().Full())
    {
        blocks.emplace_back();
    }
    blocks.back().Add(byte);
}

int Output::Reserve(int iSize)
{
    // Count current size.
    int iLength = 0;
    for (const DataBlock &blk : blocks)
    {
        iLength += blk.m_iUsed;
    }

    // Add 'size' bytes as reserved space.
    for (int i = 0; i < iSize; i++)
    {
        Uint8(0);
    }
    return iLength;
}

void Output::Write(int iAddress, unsigned char iValue)
{
    int iOffset = 0;
    size_t i = 0;
    while (i < blocks.size() && iOffset + blocks[i].m_iUsed < iAddress)
    {
        iOffset += blocks[i].m_iUsed;
        i++;
    }
    assert(i < blocks.size());
    iAddress -= iOffset;
    assert(iAddress >= 0 && iAddress < BUF_SIZE);
    blocks[i].buffer[iAddress] = iValue;
}

void Output::Write(const char *fname)
{
    FILE *handle = fopen(fname, "wb");
    for (DataBlock &blk : blocks)
    {
        blk.Write(handle);
    }
    fclose(handle);
}

// vim: et sw=4 ts=4 sts=4
