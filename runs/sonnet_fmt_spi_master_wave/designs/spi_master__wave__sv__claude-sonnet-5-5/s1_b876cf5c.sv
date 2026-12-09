module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       empty,
    output logic       full
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] count;
    logic       push_ok, pop_ok;

    assign empty   = (count == 3'd0);
    assign full    = (count == 3'd4);
    assign push_ok = push & ~full;
    assign pop_ok  = pop & ~empty;
    assign dout    = mem[rp];

    always_ff @(posedge clk) begin
        if (push_ok) mem[wp] <= din;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp    <= 2'd0;
            rp    <= 2'd0;
            count <= 3'd0;
        end else if (clr) begin
            wp    <= 2'd0;
            rp    <= 2'd0;
            count <= 3'd0;
        end else begin
            if (push_ok) wp <= wp + 2'd1;
            if (pop_ok)  rp <= rp + 2'd1;
            count <= count + {2'b00, push_ok} - {2'b00, pop_ok};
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
    typedef enum logic [0:0] {S_IDLE = 1'b0, S_RUN = 1'b1} state_t;
    state_t state;

    // registers
    logic       spie, spe, res_b, cpol, cpha;
    logic [1:0] spr;
    logic [1:0] espr, icnt;
    logic [3:0] sper_res;
    logic       spif, wcol;

    // core
    logic [10:0] cnt;
    logic [10:0] half_m1;
    logic [3:0]  edgecnt;
    logic [7:0]  tx, rx;
    logic        sck_q, mosi_q;
    logic [1:0]  tcount;

    logic ack;
    logic acc;
    logic tick, lead, sample_now, shift_now, last;

    // FIFOs
    logic       wf_push, wf_pop, wf_empty, wf_full;
    logic [7:0] wf_dout;
    logic       rf_push, rf_pop, rf_empty, rf_full;
    logic [7:0] rf_din, rf_dout;

    assign ack_o = ack;
    assign acc   = cyc_i & stb_i & ~ack;

    always_comb begin
        case ({espr, spr})
            4'd0:    half_m1 = 11'd0;
            4'd1:    half_m1 = 11'd1;
            4'd2:    half_m1 = 11'd3;
            4'd3:    half_m1 = 11'd15;
            4'd4:    half_m1 = 11'd31;
            4'd5:    half_m1 = 11'd7;
            4'd6:    half_m1 = 11'd63;
            4'd7:    half_m1 = 11'd127;
            4'd8:    half_m1 = 11'd255;
            4'd9:    half_m1 = 11'd511;
            4'd10:   half_m1 = 11'd1023;
            default: half_m1 = 11'd2047;
        endcase
    end

    assign tick       = (cnt == half_m1);
    assign lead       = ~edgecnt[0];
    assign sample_now = tick & (state == S_RUN) & (cpha ? ~lead : lead);
    assign shift_now  = tick & (state == S_RUN) & (cpha ? lead : ~lead);
    assign last       = tick & (state == S_RUN) & (edgecnt == 4'd15);

    assign rf_din  = cpha ? {rx[6:0], miso_i} : rx;
    assign rf_push = last & ~rf_full;
    assign wf_pop  = (state == S_IDLE) & spe & ~wf_empty;
    assign wf_push = acc & we_i & (adr_i == 2'd2) & spe & ~wf_full;
    assign rf_pop  = acc & ~we_i & (adr_i == 2'd2) & spe & ~rf_empty;

    spi_fifo4 u_wf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .empty(wf_empty), .full(wf_full)
    );

    spi_fifo4 u_rf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(rf_push), .pop(rf_pop), .din(rf_din),
        .dout(rf_dout), .empty(rf_empty), .full(rf_full)
    );

    assign sck_o  = spe ? ((state == S_RUN) ? sck_q : cpol) : 1'b0;
    assign mosi_o = mosi_q;
    assign inta_o = spif & spie;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spie     <= 1'b0;
            spe      <= 1'b0;
            res_b    <= 1'b0;
            cpol     <= 1'b0;
            cpha     <= 1'b0;
            spr      <= 2'b00;
            espr     <= 2'b00;
            icnt     <= 2'b00;
            sper_res <= 4'b0000;
            spif     <= 1'b0;
            wcol     <= 1'b0;
            ack      <= 1'b0;
            dat_o    <= 8'h00;
            state    <= S_IDLE;
            cnt      <= 11'd0;
            edgecnt  <= 4'd0;
            tx       <= 8'h00;
            rx       <= 8'h00;
            sck_q    <= 1'b0;
            mosi_q   <= 1'b0;
            tcount   <= 2'd0;
        end else begin
            ack <= acc;

            // bus access
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: begin
                            spr   <= dat_i[1:0];
                            cpha  <= dat_i[2];
                            cpol  <= dat_i[3];
                            res_b <= dat_i[5];
                            spe   <= dat_i[6];
                            spie  <= dat_i[7];
                        end
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd3: begin
                            espr     <= dat_i[1:0];
                            sper_res <= dat_i[5:2];
                            icnt     <= dat_i[7:6];
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= {spie, spe, res_b, 1'b1, cpol, cpha, spr};
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= {icnt, sper_res, espr};
                    endcase
                end
            end

            // core
            if (!spe) begin
                state   <= S_IDLE;
                cnt     <= 11'd0;
                edgecnt <= 4'd0;
                tcount  <= 2'd0;
                spif    <= 1'b0;
                wcol    <= 1'b0;
                sck_q   <= cpol;
            end else begin
                if (acc & we_i & (adr_i == 2'd2) & wf_full) wcol <= 1'b1;

                case (state)
                    S_IDLE: begin
                        sck_q   <= cpol;
                        cnt     <= 11'd0;
                        edgecnt <= 4'd0;
                        if (!wf_empty) begin
                            state <= S_RUN;
                            if (cpha) begin
                                tx <= wf_dout;
                            end else begin
                                tx     <= {wf_dout[6:0], 1'b0};
                                mosi_q <= wf_dout[7];
                            end
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt     <= 11'd0;
                            sck_q   <= ~sck_q;
                            edgecnt <= edgecnt + 4'd1;
                            if (sample_now) rx <= {rx[6:0], miso_i};
                            if (shift_now) begin
                                mosi_q <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (last) begin
                                state <= S_IDLE;
                                if (tcount == icnt) begin
                                    spif   <= 1'b1;
                                    tcount <= 2'd0;
                                end else begin
                                    tcount <= tcount + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
