module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;

    assign full  = (cnt == 3'd4);
    assign empty = (cnt == 3'd0);
    assign dout  = mem[rp];

    logic do_push, do_pop;
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;

    always_ff @(posedge clk) begin
        if (do_push) mem[wp] <= din;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            case ({do_push, do_pop})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
        end
    end
endmodule

module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);
    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIN} state_t;
    state_t state;

    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic [11:0] cnt, hm1;
    logic [3:0]  ev;
    logic        sck_r;
    logic [7:0]  tx, rx;
    logic [1:0]  tcount;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic acc;
    assign acc = cyc_i & stb_i & ~ack_o;

    // FIFOs
    logic [7:0] wdata, rdata;
    logic       wfull, wempty, rfull, rempty;
    logic       wpush, wpop, rpush, rpop;

    assign wpush = acc & we_i & (adr_i == 2'd2) & spe;
    assign rpop  = acc & ~we_i & (adr_i == 2'd2);
    assign wpop  = (state == S_IDLE) & spe & ~wempty;
    assign rpush = (state == S_FIN) & spe;

    spi_fifo4 wfifo (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(wpush), .pop(wpop), .din(dat_i),
        .dout(wdata), .full(wfull), .empty(wempty)
    );
    spi_fifo4 rfifo (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(rpush), .pop(rpop), .din(rx),
        .dout(rdata), .full(rfull), .empty(rempty)
    );

    // half-period count minus one
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:    hm1 = 12'd0;
            4'd1:    hm1 = 12'd1;
            4'd2:    hm1 = 12'd3;
            4'd3:    hm1 = 12'd15;
            4'd4:    hm1 = 12'd31;
            4'd5:    hm1 = 12'd7;
            4'd6:    hm1 = 12'd63;
            4'd7:    hm1 = 12'd127;
            4'd8:    hm1 = 12'd255;
            4'd9:    hm1 = 12'd511;
            4'd10:   hm1 = 12'd1023;
            default: hm1 = 12'd2047;
        endcase
    end

    logic tick;
    assign tick = (cnt == hm1);

    logic [7:0] spsr_val;
    assign spsr_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    assign sck_o = spe ? sck_r : 1'b0;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
            state  <= S_IDLE;
            cnt    <= 12'd0;
            ev     <= 4'd0;
            sck_r  <= 1'b0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            mosi_o <= 1'b0;
            tcount <= 2'd0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
        end else begin
            ack_o  <= acc;
            inta_o <= spif & spcr[7];

            // bus accesses
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd3: sper <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (spe && wfull) wcol <= 1'b1;
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0:    dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        2'd1:    dat_o <= spsr_val;
                        2'd2:    dat_o <= rdata;
                        default: dat_o <= sper;
                    endcase
                end
            end

            // core
            if (!spe) begin
                state  <= S_IDLE;
                cnt    <= 12'd0;
                ev     <= 4'd0;
                sck_r  <= cpol;
                tcount <= 2'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        cnt   <= 12'd0;
                        ev    <= 4'd0;
                        if (!wempty) begin
                            tx     <= cpha ? wdata : {wdata[6:0], 1'b0};
                            mosi_o <= wdata[7];
                            state  <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt   <= 12'd0;
                            sck_r <= ~sck_r;
                            ev    <= ev + 4'd1;
                            if (ev[0] == cpha)
                                rx <= {rx[6:0], miso_i};
                            if (ev[0] != cpha) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (ev == 4'd15) state <= S_FIN;
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end
                    default: begin // S_FIN
                        state <= S_IDLE;
                        if (tcount == sper[7:6]) begin
                            tcount <= 2'd0;
                            spif   <= 1'b1;
                        end else begin
                            tcount <= tcount + 2'd1;
                        end
                    end
                endcase
            end
        end
    end
endmodule
