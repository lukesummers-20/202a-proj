module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {IDLE, ADDR, WPTR, WDATA, TX} st_t;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_d, sda_d;
    logic [2:0] scl_c, sda_c;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_d  <= 1'b1; sda_d  <= 1'b1;
            scl_c  <= 3'd0; sda_c  <= 3'd0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_d  <= scl_f; sda_d  <= sda_f;
            if (scl_s2 == scl_f) scl_c <= 3'd0;
            else if (scl_c == 3'd4) begin scl_f <= scl_s2; scl_c <= 3'd0; end
            else scl_c <= scl_c + 3'd1;
            if (sda_s2 == sda_f) sda_c <= 3'd0;
            else if (sda_c == 3'd4) begin sda_f <= sda_s2; sda_c <= 3'd0; end
            else sda_c <= sda_c + 3'd1;
        end
    end

    logic rise, fall, start_c, stop_c;
    always_comb begin
        rise    = scl_f & ~scl_d;
        fall    = ~scl_f & scl_d;
        start_c = scl_f & ~sda_f & sda_d;
        stop_c  = scl_f & sda_f & ~sda_d;
    end

    st_t        st;
    logic [3:0] cnt;
    logic [7:0] sh, txd, ptr;
    logic       mack, first_tx;

    logic [7:0] rd;
    always_comb begin
        case (ptr)
            8'd0:    rd = reg0_o;
            8'd1:    rd = reg1_o;
            8'd2:    rd = reg2_o;
            8'd3:    rd = reg3_o;
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            st       <= IDLE;
            cnt      <= 4'd0;
            sh       <= 8'h00;
            txd      <= 8'hFF;
            ptr      <= 8'h00;
            mack     <= 1'b0;
            first_tx <= 1'b0;
            sda_o    <= 1'b1;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
        end else begin
            if (start_c) begin
                st       <= ADDR;
                cnt      <= 4'd0;
                sda_o    <= 1'b1;
                first_tx <= 1'b0;
            end else if (stop_c) begin
                st       <= IDLE;
                cnt      <= 4'd0;
                sda_o    <= 1'b1;
                first_tx <= 1'b0;
            end else if (rise) begin
                if (st != IDLE) begin
                    if (cnt < 4'd8) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (cnt == 4'd8) begin
                        cnt <= 4'd9;
                        if (st == TX && !first_tx) mack <= ~sda_f;
                    end
                end
            end else if (fall) begin
                if (st != IDLE) begin
                    if (cnt == 4'd8) begin
                        case (st)
                            ADDR: begin
                                if (sh[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    if (sh[0]) begin
                                        st       <= TX;
                                        first_tx <= 1'b1;
                                    end else begin
                                        st <= WPTR;
                                    end
                                end else begin
                                    st <= IDLE;
                                end
                            end
                            WPTR: begin
                                ptr   <= sh;
                                sda_o <= 1'b0;
                                st    <= WDATA;
                            end
                            WDATA: begin
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= sh;
                                        2'd1: reg1_o <= sh;
                                        2'd2: reg2_o <= sh;
                                        default: reg3_o <= sh;
                                    endcase
                                end
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                            end
                            default: begin // TX
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                            end
                        endcase
                    end else if (cnt == 4'd9) begin
                        cnt <= 4'd0;
                        if (st == TX) begin
                            first_tx <= 1'b0;
                            if (first_tx || mack) begin
                                txd   <= rd;
                                sda_o <= rd[7];
                            end else begin
                                st    <= IDLE;
                                sda_o <= 1'b1;
                            end
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end else begin
                        if (st == TX) sda_o <= txd[~cnt[2:0]];
                    end
                end
            end
        end
    end

endmodule
