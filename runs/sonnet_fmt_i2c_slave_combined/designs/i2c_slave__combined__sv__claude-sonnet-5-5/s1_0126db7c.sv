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

    typedef enum logic [3:0] {
        IDLE  = 4'd0,
        ADDR  = 4'd1,
        WPTR  = 4'd2,
        WDATA = 4'd3,
        PACK  = 4'd4,
        ACK   = 4'd5,
        TX    = 4'd6,
        MACK  = 4'd7,
        MACK2 = 4'd8
    } state_t;

    state_t state, nxt;

    // synchronizers and glitch filters
    logic s1, s2, d1, d2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [7:0] tx_sh;
    logic [3:0] cnt;

    logic [7:0] rd_data;
    always_comb begin
        rd_data = 8'h00;
        case (ptr)
            8'd0: rd_data = reg0_o;
            8'd1: rd_data = reg1_o;
            8'd2: rd_data = reg2_o;
            8'd3: rd_data = reg3_o;
            8'd4: rd_data = reg4_i;
            8'd5: rd_data = reg5_i;
            8'd6: rd_data = reg6_i;
            8'd7: rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    logic [7:0] rx_byte;
    assign rx_byte = {shift[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1; s2 <= 1'b1; d1 <= 1'b1; d2 <= 1'b1;
            scl_f <= 1'b1; sda_f <= 1'b1; scl_p <= 1'b1; sda_p <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
            state <= IDLE;
            nxt <= IDLE;
            sda_o <= 1'b1;
            ptr <= 8'h00;
            shift <= 8'h00;
            tx_sh <= 8'h00;
            cnt <= 4'd0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            // synchronizers
            s1 <= scl; s2 <= s1;
            d1 <= sda_i; d2 <= d1;
            // glitch filters: input must differ for 5 consecutive cycles
            if (s2 == scl_f) scl_cnt <= 3'd0;
            else if (scl_cnt == 3'd4) begin
                scl_f <= s2;
                scl_cnt <= 3'd0;
            end else scl_cnt <= scl_cnt + 3'd1;
            if (d2 == sda_f) sda_cnt <= 3'd0;
            else if (sda_cnt == 3'd4) begin
                sda_f <= d2;
                sda_cnt <= 3'd0;
            end else sda_cnt <= sda_cnt + 3'd1;
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= ADDR;
                cnt <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    ADDR, WPTR, WDATA: begin
                        if (scl_rise) begin
                            shift <= rx_byte;
                            if (cnt == 4'd7) begin
                                cnt <= 4'd0;
                                case (state)
                                    ADDR: begin
                                        if (rx_byte[7:1] == 7'h3C) begin
                                            nxt <= rx_byte[0] ? TX : WPTR;
                                            state <= PACK;
                                        end else begin
                                            state <= IDLE;
                                        end
                                    end
                                    WPTR: begin
                                        ptr <= rx_byte;
                                        nxt <= WDATA;
                                        state <= PACK;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= rx_byte;
                                            8'd1: reg1_o <= rx_byte;
                                            8'd2: reg2_o <= rx_byte;
                                            8'd3: reg3_o <= rx_byte;
                                            default: ;
                                        endcase
                                        ptr <= ptr + 8'd1;
                                        nxt <= WDATA;
                                        state <= PACK;
                                    end
                                endcase
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    PACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= ACK;
                        end
                    end
                    ACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            if (nxt == TX) begin
                                sda_o <= rd_data[7];
                                tx_sh <= {rd_data[6:0], 1'b0};
                                cnt <= 4'd1;
                                ptr <= ptr + 8'd1;
                                state <= TX;
                            end else begin
                                state <= nxt;
                                cnt <= 4'd0;
                            end
                        end
                    end
                    TX: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= MACK;
                            end else begin
                                sda_o <= tx_sh[7];
                                tx_sh <= {tx_sh[6:0], 1'b0};
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    MACK: begin
                        if (scl_rise) begin
                            if (!sda_f) state <= MACK2;
                            else        state <= IDLE;
                        end
                    end
                    MACK2: begin
                        if (scl_fall) begin
                            sda_o <= rd_data[7];
                            tx_sh <= {rd_data[6:0], 1'b0};
                            cnt <= 4'd1;
                            ptr <= ptr + 8'd1;
                            state <= TX;
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
